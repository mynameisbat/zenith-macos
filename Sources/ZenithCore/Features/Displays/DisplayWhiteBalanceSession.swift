import Foundation
import Observation
import Synchronization

/// What a white-balance session needs of one external display: its DDC conversation and the serial queue every call to
/// that display goes through (`DisplayBrightnessService.whiteBalanceLink(for:)`).
public struct DisplayWhiteBalanceLink: Sendable {
    public let displayID: UInt32
    public let name: String
    /// `DisplayDescriptor.key`: what the original values are remembered by.
    public let key: String
    let device: DDCDevice
    let queue: DispatchQueue

    init(displayID: UInt32, name: String, key: String, device: DDCDevice, queue: DispatchQueue) {
        self.displayID = displayID
        self.name = name
        self.key = key
        self.device = device
        self.queue = queue
    }

    /// Runs `work` on the display's queue.
    func run<Result: Sendable>(_ work: @escaping @Sendable (DDCDevice) -> Result) async -> Result {
        await withCheckedContinuation { continuation in
            queue.async { [device] in continuation.resume(returning: work(device)) }
        }
    }
}

/// Writes VCP features one at a time, waiting `gap` after each. A monitor tried with this (an LG over HDMI) silently
/// dropped a "Set VCP" that came less than about 0.3 s after the one before, although the bus took every write, so
/// three gains sent the usual 10 ms apart changed only the first. Only the latest value of each feature is kept, in
/// the order the features were last asked for (a restore can put the gains back before the preset).
final class PacedVCPWriter: Sendable {
    private struct State {
        var pending: [(code: UInt8, value: UInt16)] = []
        var isDraining = false
        var idleWaiters: [CheckedContinuation<Void, Never>] = []
    }

    private let device: DDCDevice
    private let queue: DispatchQueue
    let gap: TimeInterval
    private let state = Mutex(State())

    init(device: DDCDevice, queue: DispatchQueue, gap: TimeInterval) {
        self.device = device
        self.queue = queue
        self.gap = gap
    }

    func submit(_ writes: [(code: UInt8, value: UInt16)]) {
        let starts = state.withLock { state in
            for write in writes {
                state.pending.removeAll { $0.code == write.code }
                state.pending.append(write)
            }
            guard !state.isDraining, !state.pending.isEmpty else { return false }
            state.isDraining = true
            return true
        }
        if starts { queue.async { self.drain() } }
    }

    /// Returns once everything submitted so far has been written.
    func idle() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let isIdle = state.withLock { state in
                if state.isDraining { state.idleWaiters.append(continuation) }
                return !state.isDraining
            }
            if isIdle { continuation.resume() }
        }
    }

    private func drain() {
        while true {
            let (next, waiters) = state.withLock { state -> ((code: UInt8, value: UInt16)?, [CheckedContinuation<Void, Never>]) in
                guard !state.pending.isEmpty else {
                    state.isDraining = false
                    let waiters = state.idleWaiters
                    state.idleWaiters = []
                    return (nil, waiters)
                }
                return (state.pending.removeFirst(), [])
            }
            guard let next else {
                waiters.forEach { $0.resume() }
                return
            }
            device.write(next.code, value: next.value)
            if gap > 0 { Thread.sleep(forTimeInterval: gap) }
        }
    }
}

/// One "Match White" session for an external display: reads its preset and gains, moves them as the user answers
/// (`WhiteBalanceSearch`) or drags a slider, and puts them back on Cancel.
///
/// The first change Zenith ever makes to a display saves what it had before (`DisplayPreferences`, per
/// `DisplayDescriptor.key`; see `saveOriginal`), so "Restore Original" works in a later session too. The gains only apply in a User colour
/// mode, so a session on a monitor in a factory preset (6500 K, sRGB) asks to switch to its User mode before the first
/// question; changing a gain by hand switches it as well (most monitors do that by themselves, Zenith asks for it).
///
/// Many monitors keep the User mode's gains apart from the factory presets', and those may be the user's own
/// calibration. So the gains are read again once the monitor is in that mode, before anything is written over them:
/// they are where the questions start, and what Cancel and "Restore Original" put back there.
@MainActor
@Observable
public final class DisplayWhiteBalanceSession {
    public enum Phase: Equatable, Sendable {
        case loading
        /// Gains and preset can be changed.
        case ready
        /// Only the preset answered: the factory presets can be picked, nothing else.
        case presetsOnly
        /// The display answered neither.
        case unsupported
    }

    /// Time between two DDC writes (see `PacedVCPWriter`).
    public static let writeGap: TimeInterval = 0.35

    public private(set) var phase: Phase = .loading
    public private(set) var gains = WhiteBalanceGains(red: 50, green: 50, blue: 50)
    public private(set) var maximum: UInt16 = 100
    /// VCP 0x14 as last read or set; `nil` when the monitor does not answer it.
    public private(set) var preset: UInt8?
    /// The presets the monitor lists in its capabilities, `nil` when it lists none.
    public private(set) var listedPresets: [UInt8]?
    public private(set) var search = WhiteBalanceSearch()
    /// The gains were changed by hand since the search began: its questions are over until Start Over.
    public private(set) var isAdjustedByHand = false
    /// Zenith has saved what this display had before Zenith first changed it.
    public private(set) var hasSavedOriginal = false
    /// What the monitor is in the middle of. Until it is done nothing else is changed; only a slider moved on the way
    /// to the User mode is remembered.
    private var transition: Transition?

    private enum Transition { case toUserMode, restoring }

    public let displayName: String
    private let link: DisplayWhiteBalanceLink?
    private let preferences: DisplayPreferences
    private let writer: PacedVCPWriter?
    /// The gains the search measures its adjustment from.
    @ObservationIgnored
    private var base = WhiteBalanceGains(red: 50, green: 50, blue: 50)
    /// What Cancel puts back.
    @ObservationIgnored
    private var atStart: WhiteBalanceState?
    @ObservationIgnored
    private var hasWritten = false
    /// The transition under way or the last one. Closing waits for it.
    @ObservationIgnored
    private var transitionTask: Task<Void, Never>?
    /// Gains moved by hand before the monitor was in its User mode, to be set there.
    @ObservationIgnored
    private var movedByHand: [WhiteBalanceChannel: UInt16] = [:]

    public init(link: DisplayWhiteBalanceLink, preferences: DisplayPreferences = .shared, writeGap: TimeInterval = writeGap) {
        self.link = link
        self.displayName = link.name
        self.preferences = preferences
        self.writer = PacedVCPWriter(device: link.device, queue: link.queue, gap: writeGap)
        self.hasSavedOriginal = preferences.whiteBalanceOriginal(forDisplayKey: link.key) != nil
    }

    /// A session that shows these values and talks to nothing (the screenshot renderer).
    public init(previewName: String, gains: WhiteBalanceGains, preset: UInt8?, listedPresets: [UInt8]?, answers: [WhiteBalanceSearch.Answer] = []) {
        link = nil
        writer = nil
        displayName = previewName
        preferences = DisplayPreferences(defaults: nil)
        phase = .ready
        base = gains
        self.preset = preset
        self.listedPresets = listedPresets
        for answer in answers { search.answer(answer) }
        self.gains = search.adjustment.gains(from: gains, maximum: 100)
    }

    /// Whether the gains apply as the display is set now. A display that does not report its preset counts as yes.
    public var isInUserMode: Bool { preset.map(DisplayColorPreset.isUser) ?? true }

    /// The factory presets offered as a one-click starting point (6500 K, sRGB).
    public var referencePresets: [UInt8] { DisplayColorPreset.referencePresets(listed: listedPresets) }

    /// The monitor is changing to its User mode or getting its values back; the controls wait for it.
    public var isBusy: Bool { transition != nil }

    /// Whether the questions can be asked now.
    public var canAnswer: Bool { phase == .ready && isInUserMode && !isBusy && !isAdjustedByHand && search.stage != .done }

    /// The User mode this session works in: the one the display began in, if it was in one, else the first it lists.
    /// Never a second one, so there is only one to put back.
    private var userMode: UInt8 {
        if let began = atStart?.preset, DisplayColorPreset.isUser(began) { return began }
        return DisplayColorPreset.userPreset(listed: listedPresets)
    }

    // MARK: Reading

    private struct GainReading: Equatable, Sendable {
        var gains: WhiteBalanceGains
        var maximum: UInt16
    }

    private struct Reading: Sendable {
        var preset: UInt8?
        var gains: GainReading?
        var listed: [UInt8]?
    }

    /// How often a monitor that was just told to change its mode is asked whether it has.
    private nonisolated static let settleAttempts = 4
    /// How often gains are put back that the monitor turns out not to have taken.
    private nonisolated static let restoreAttempts = 3

    /// `nil` when the monitor does not answer all three.
    private nonisolated static func readGains(_ device: DDCDevice) -> GainReading? {
        var gains = WhiteBalanceGains(red: 0, green: 0, blue: 0)
        var highest: UInt16 = 0
        for channel in WhiteBalanceChannel.allCases {
            guard case let .value(current, maximum) = device.read(channel.code), maximum > 0 else { return nil }
            gains[channel] = current
            if highest == 0 { highest = maximum }
        }
        return GainReading(gains: gains.clamped(to: highest), maximum: highest)
    }

    /// Returns once the monitor says that it is in `mode`, or after a few tries: some never say it.
    private nonisolated static func waitForMode(_ mode: UInt8, on device: DDCDevice, pause: TimeInterval) {
        for _ in 0..<settleAttempts {
            if case let .value(current, _) = device.read(VCPCode.colorPreset), UInt8(truncatingIfNeeded: current) == mode { return }
            Thread.sleep(forTimeInterval: pause)
        }
    }

    /// The gains the monitor has in the mode it was just put in: two readings that agree, because it may still answer
    /// with the old mode's. `nil` when it does not say.
    private nonisolated static func settledGains(_ device: DDCDevice, pause: TimeInterval) -> GainReading? {
        var last: GainReading?
        for attempt in 0..<settleAttempts {
            if attempt > 0 { Thread.sleep(forTimeInterval: pause) }
            let reading = readGains(device)
            if let reading, reading == last { return reading }
            last = reading
        }
        return nil
    }

    /// Reads the preset, the gains and (taking about a second) the presets the monitor lists.
    public func load() async {
        guard let link else { return }
        let reading = await link.run { device in
            var reading = Reading()
            if case let .value(current, _) = device.read(VCPCode.colorPreset), current != 0 {
                reading.preset = UInt8(truncatingIfNeeded: current)
            }
            reading.gains = Self.readGains(device)
            if reading.preset != nil || reading.gains != nil {
                reading.listed = device.readCapabilities().flatMap(DisplayColorPreset.parseCapabilities)
            }
            return reading
        }
        apply(reading)
    }

    private func apply(_ reading: Reading) {
        preset = reading.preset
        listedPresets = reading.listed
        if let read = reading.gains {
            maximum = read.maximum
            gains = read.gains
            base = read.gains
            phase = .ready
        } else {
            phase = reading.preset != nil ? .presetsOnly : .unsupported
        }
        // A factory preset's gains are shown but never put back (`WhiteBalanceState.gains`).
        atStart = phase == .unsupported ? nil
            : WhiteBalanceState(preset: reading.preset, gains: isInUserMode ? reading.gains?.gains : nil)
    }

    // MARK: Changing

    /// Puts the monitor in its User colour mode, where the gains apply; the questions start from the gains it has
    /// there. Takes about a second (`isBusy`); `finish()` waits for it.
    public func switchToUserMode() {
        guard phase == .ready, !isInUserMode, !isBusy, let link, let writer, let before = preset else { return }
        let mode = userMode
        willWrite()
        transition = .toUserMode
        preset = mode
        writer.submit([(VCPCode.colorPreset, UInt16(mode))])
        transitionTask = Task {
            await writer.idle()
            let reading = await link.run { device in
                Self.waitForMode(mode, on: device, pause: writer.gap)
                return Self.settledGains(device, pause: writer.gap)
            }
            arrived(in: mode, with: reading, from: before)
        }
    }

    private func arrived(in mode: UInt8, with reading: GainReading?, from before: UInt8) {
        let moved = movedByHand
        movedByHand = [:]
        transition = nil
        guard let reading else {
            // Its gains there are not known, so they could not be put back: nothing is written over them, and the
            // monitor returns to the preset it was in.
            preset = before
            writer?.submit([(VCPCode.colorPreset, UInt16(before))])
            gains = base
            restartSearch()
            return
        }
        maximum = reading.maximum
        gains = reading.gains
        restartSearch()
        if atStart?.gainsPreset == nil {
            // The first time there: these are the user's own.
            atStart = WhiteBalanceState(preset: atStart?.preset, gains: reading.gains, gainsPreset: mode)
            saveOriginal()
        }
        guard !moved.isEmpty else { return }
        var next = gains
        for (channel, value) in moved { next[channel] = min(value, maximum) }
        isAdjustedByHand = true
        send(next)
    }

    /// Answers the current question and moves the gains to the next guess.
    public func answer(_ answer: WhiteBalanceSearch.Answer) {
        guard canAnswer else { return }
        search.answer(answer)
        send(search.adjustment.gains(from: base, maximum: maximum))
    }

    /// Takes the last answer back.
    public func undo() {
        guard phase == .ready, !isBusy, !isAdjustedByHand, search.canUndo else { return }
        search.undo()
        send(search.adjustment.gains(from: base, maximum: maximum))
    }

    /// Asks the questions again, starting from the gains the display has now.
    public func startOver() {
        guard phase == .ready, !isBusy else { return }
        restartSearch()
    }

    /// Sets one gain by hand (the sliders). Ends the questions until Start Over. In a factory preset the monitor goes
    /// to its User mode first, and only the gains that were moved are changed there.
    public func setGain(_ value: UInt16, for channel: WhiteBalanceChannel) {
        guard phase == .ready, transition != .restoring else { return }
        var next = gains
        next[channel] = min(value, maximum)
        guard next != gains else { return }
        isAdjustedByHand = true
        guard isBusy || !isInUserMode else {
            send(next)
            return
        }
        gains = next
        movedByHand[channel] = next[channel]
        switchToUserMode()
    }

    /// Switches the monitor to a factory preset. The questions start again (they need the User mode).
    public func applyPreset(_ code: UInt8) {
        guard phase == .ready || phase == .presetsOnly, !isBusy, code != preset else { return }
        willWrite()
        preset = code
        writer?.submit([(VCPCode.colorPreset, UInt16(code))])
        restartSearch()
    }

    /// Puts back the preset and gains the display had when the session began, and waits until they are written.
    public func cancel() async {
        await transitionTask?.value
        if hasWritten, let atStart {
            transition = .restoring
            await restore(atStart)
            transition = nil
        }
        await writer?.idle()
    }

    /// Keeps what is set; returns once it is written.
    public func finish() async {
        await transitionTask?.value
        await writer?.idle()
    }

    /// Puts back what the display had before Zenith first changed it, and forgets it.
    public func restoreOriginal() async {
        await transitionTask?.value
        guard !isBusy, let link, let original = preferences.whiteBalanceOriginal(forDisplayKey: link.key) else { return }
        transition = .restoring
        let task = Task {
            await restore(original)
            // Forgotten only now: quitting halfway must not lose the values that are not back yet.
            preferences.setWhiteBalanceOriginal(nil, forDisplayKey: link.key)
            hasSavedOriginal = false
            // The values now on the display are its own again: nothing to undo on Cancel, nothing new to save.
            atStart = original
            hasWritten = false
            restartSearch()
            transition = nil
        }
        transitionTask = task
        await task.value
    }

    /// Puts back the original of a display without a session (Settings' "Restore Original"): does not read its values.
    public static func restoreOriginal(using link: DisplayWhiteBalanceLink, preferences: DisplayPreferences = .shared, writeGap: TimeInterval = writeGap) async {
        let session = DisplayWhiteBalanceSession(link: link, preferences: preferences, writeGap: writeGap)
        await session.restoreOriginal()
    }

    /// Puts `state` back, one step after the other. The gains go into the User mode they belong to: in any other a
    /// monitor ignores them, or gives them to the wrong mode. The preset goes last, because writing a gain moves most
    /// monitors to their User mode.
    private func restore(_ state: WhiteBalanceState) async {
        guard let link, let writer else { return }
        if let saved = state.gains {
            // A monitor in the middle of changing its mode can drop what it is sent, so it is asked what it has now.
            // Without the mode there is nothing to compare: the gains it shows may be another mode's.
            for attempt in 0..<(state.gainsPreset == nil ? 1 : Self.restoreAttempts) {
                if let mode = state.gainsPreset, mode != preset || attempt > 0 {
                    writer.submit([(VCPCode.colorPreset, UInt16(mode))])
                    await writer.idle()
                    await link.run { Self.waitForMode(mode, on: $0, pause: writer.gap) }
                    preset = mode
                }
                writer.submit(WhiteBalanceChannel.allCases.map { ($0.code, saved[$0]) })
                await writer.idle()
                guard let now = await link.run({ Self.readGains($0) }), now.gains != saved else { break }
            }
            gains = saved
        }
        if let wanted = state.preset {
            writer.submit([(VCPCode.colorPreset, UInt16(wanted))])
            await writer.idle()
            preset = wanted
        }
    }

    /// Writes the gains that changed. Only called in the User mode.
    private func send(_ next: WhiteBalanceGains) {
        willWrite()
        let writes = WhiteBalanceChannel.allCases.filter { next[$0] != gains[$0] }.map { (code: $0.code, value: next[$0]) }
        gains = next
        writer?.submit(writes)
    }

    private func restartSearch() {
        base = gains
        search = WhiteBalanceSearch()
        isAdjustedByHand = false
    }

    /// Before the first write of a session.
    private func willWrite() {
        guard !hasWritten else { return }
        hasWritten = true
        saveOriginal()
    }

    /// Saves what this display had before Zenith first changed it: its preset, and the gains of its User mode. When the
    /// first change was only a preset, the gains join it once Zenith knows them, which may be in a later session but is
    /// always before it writes one. What is saved already stays.
    private func saveOriginal() {
        guard let link, let atStart else { return }
        var original = preferences.whiteBalanceOriginal(forDisplayKey: link.key) ?? WhiteBalanceState(preset: atStart.preset, gains: nil)
        if original.gains == nil {
            original.gains = atStart.gains
            original.gainsPreset = atStart.gainsPreset
        }
        preferences.setWhiteBalanceOriginal(original, forDisplayKey: link.key)
        hasSavedOriginal = true
    }
}
