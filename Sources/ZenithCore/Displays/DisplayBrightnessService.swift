import AppKit
import Combine
import Foundation

/// How a display's brightness is changed.
public enum DisplayBackend: String, Sendable, Equatable {
    /// DDC/CI over the display's cable: the monitor's own backlight.
    case ddc
    /// DisplayServices: the built-in display and Apple displays.
    case appleNative
    /// Software: the picture's gamma table is scaled down. The backlight stays as it is.
    case gamma
    /// Nothing works on this display.
    case none
}

/// Which backend a display gets, from what it turned out to support: its own brightness control first, then DDC, then
/// software dimming.
public enum DisplayBackendPolicy {
    public static func choose(nativeCanChange: Bool, ddcBrightnessReadable: Bool, gammaAvailable: Bool) -> DisplayBackend {
        if nativeCanChange { return .appleNative }
        if ddcBrightnessReadable { return .ddc }
        return gammaAvailable ? .gamma : .none
    }
}

/// One display as the Displays page shows it.
public struct ControlledDisplay: Identifiable, Equatable, Sendable {
    /// The `CGDirectDisplayID`.
    public let id: UInt32
    public var name: String
    public var isBuiltIn: Bool
    public var backend: DisplayBackend
    /// Still finding out what the display supports (a DDC read takes a moment).
    public var isProbing: Bool
    /// 0...1.
    public var brightness: Double
    /// 0...1 when the display takes volume over DDC, else `nil`.
    public var volume: Double?
    /// The input the monitor shows (VCP 0x60, `DisplayInputSource`) when it answers that over DDC, else `nil`.
    public var inputSource: UInt8?
    /// The inputs the monitor lists in its capabilities; `nil` until they are read, or when it lists none (a menu
    /// then offers `DisplayInputSource.common`).
    public var inputSources: [UInt8]?

    /// What an input menu offers for this display: its own list or the common one, always with the current input.
    public var inputMenu: [UInt8] { DisplayInputSource.menu(listed: inputSources, current: inputSource) }

    public init(
        id: UInt32, name: String, isBuiltIn: Bool, backend: DisplayBackend, isProbing: Bool = false, brightness: Double = 1,
        volume: Double? = nil, inputSource: UInt8? = nil, inputSources: [UInt8]? = nil
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.backend = backend
        self.isProbing = isProbing
        self.brightness = brightness
        self.volume = volume
        self.inputSource = inputSource
        self.inputSources = inputSources
    }
}

/// Changes the brightness (and, over DDC, the volume) of every display.
///
/// Three backends, picked per display (`DisplayBackendPolicy`): DisplayServices for the built-in display and Apple
/// displays, DDC/CI for other monitors, and a gamma-table fallback. Everything that blocks (the DDC bus takes tens of
/// milliseconds per call) runs on a serial queue of its own for each display, never on the main thread; a slider's
/// values are coalesced (`CoalescedWriter`) so a drag sends about ten a second and the last one.
///
/// Values are read when a display shows up and when the page opens; the list is refreshed when the screen
/// configuration changes (`startObservingScreenChanges`). Nothing polls, except while external displays follow the
/// built-in one (`followsBuiltInDisplay`, off by default): then the built-in display's brightness is read about once a
/// second (every three once it has not moved for ten), and each external display is set through its own learned
/// `BrightnessSyncCurve`. Setting an external display by hand meanwhile teaches its curve. Without a built-in display
/// (lid closed, a desktop Mac) nothing is changed.
@MainActor
public final class DisplayBrightnessService: ObservableObject {
    public static let shared = DisplayBrightnessService()

    @Published public private(set) var displays: [ControlledDisplay] = []
    /// Whether the displays have been looked for once.
    @Published public private(set) var hasLoaded = false
    /// External displays follow the built-in display's brightness.
    @Published public private(set) var followsBuiltInDisplay = false
    /// External displays whose curve the user has taught (the Reset button shows for them).
    @Published public private(set) var learnedDisplayIDs: Set<UInt32> = []

    /// DDC commands per second while a slider is dragged: one every tenth of a second.
    public static let ddcWriteInterval: TimeInterval = 0.1

    private final class Runtime {
        let id: UInt32
        let queue: DispatchQueue
        /// `DisplayDescriptor.key`: what software dimming is remembered by.
        var key = ""
        var ddc: DDCDevice?
        var ddcBrightnessMaximum: UInt16 = 100
        var ddcVolumeMaximum: UInt16 = 100
        var brightnessWriter: CoalescedWriter<Double>?
        var volumeWriter: CoalescedWriter<Double>?
        /// Bumped by every change the user makes, so a read that started before it does not undo it.
        var epoch = 0

        init(id: UInt32) {
            self.id = id
            queue = DispatchQueue(label: "app.zenith.display.\(id)", qos: .userInitiated)
        }

        func resetControl() {
            ddc = nil
            brightnessWriter = nil
            volumeWriter = nil
        }
    }

    private let inventory: any DisplayInventory
    private let native: any DisplayServicesControlling
    private let dimmer: GammaDimmer
    private let timing: DDCTiming
    private let writeInterval: TimeInterval
    private let inventoryQueue = DispatchQueue(label: "app.zenith.display.inventory", qos: .userInitiated)
    private let preferences: DisplayPreferences
    private let isPreview: Bool

    private var runtimes: [UInt32: Runtime] = [:]
    private var generation = 0
    private var pendingOperations = 0
    private var chipMemory: [String: UInt8] = [:]
    /// Per `DisplayDescriptor.key`, the inputs its capabilities listed (empty: it listed none), read once per launch.
    private var inputListMemory: [String: [UInt8]] = [:]
    private var screenObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?
    private let syncInterval: TimeInterval
    private var syncTask: Task<Void, Never>?
    /// Per external display, the built-in brightness its value was last derived from.
    private var syncedAt: [UInt32: Double] = [:]

    public init(
        inventory: any DisplayInventory = SystemDisplayInventory(),
        native: any DisplayServicesControlling = DisplayServicesBridge(),
        dimmer: GammaDimmer = .shared,
        timing: DDCTiming = .standard,
        writeInterval: TimeInterval = DisplayBrightnessService.ddcWriteInterval,
        preferences: DisplayPreferences = .shared,
        syncInterval: TimeInterval = 1
    ) {
        self.inventory = inventory
        self.native = native
        self.dimmer = dimmer
        self.timing = timing
        self.writeInterval = writeInterval
        self.preferences = preferences
        self.syncInterval = syncInterval
        self.isPreview = false
        self.followsBuiltInDisplay = preferences.brightnessSyncEnabled
    }

    /// A service that shows `displays` as they are and talks to nothing (the screenshot renderer).
    public init(previewDisplays: [ControlledDisplay]) {
        inventory = SimulatedDisplayInventory(displays: [], links: [:])
        native = SimulatedDisplayServices()
        dimmer = GammaDimmer(control: SimulatedGamma())
        timing = .instant
        writeInterval = 0
        preferences = DisplayPreferences(defaults: nil)
        syncInterval = 0
        isPreview = true
        displays = previewDisplays
        hasLoaded = true
        IslandDisplaysPageSizing.displayCount = previewDisplays.count
    }

    // MARK: Looking for displays

    /// Called before the Displays page opens: the first time it looks for the displays, later it re-reads their values.
    public func pageWillOpen() {
        guard !isPreview else { return }
        if hasLoaded { reloadValues() } else { refresh() }
    }

    /// At launch: software dimming ends with the process, so a display that was dimmed that way when Zenith last ran
    /// is looked at now and dimmed again. Without any (the usual case) nothing talks to a monitor until the Displays
    /// page is opened; a monitor plugged in later gets its dimming back through `startObservingScreenChanges`.
    public func restoreSavedDimming() {
        guard !isPreview, !hasLoaded, preferences.hasGammaBrightness else { return }
        refresh()
    }

    /// Follows the screen configuration: a display that comes or goes, or is reconfigured, is looked at again, once
    /// the displays have been looked at at all (nothing talks to a monitor before the page is first opened).
    public func startObservingScreenChanges() {
        guard screenObserver == nil, !isPreview else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenParametersChanged() }
        }
    }

    private func screenParametersChanged() {
        guard hasLoaded else { return }
        // A change arrives as a burst of notifications: look once, when it has settled.
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    /// Looks at every online display again: what backend it has, and its current values.
    public func refresh() {
        guard !isPreview else { return }
        generation &+= 1
        let current = generation
        let found = inventory.onlineDisplays()
        let known = Dictionary(displays.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        syncedAt = [:]
        learnedDisplayIDs = Set(found.filter { preferences.syncCurve(forDisplayKey: $0.key).isLearned }.map(\.id))
        let foundIDs = Set(found.map(\.id))
        for id in Array(runtimes.keys) where !foundIDs.contains(id) {
            dimmer.restore(id)
            runtimes[id] = nil
        }

        var next: [ControlledDisplay] = []
        var needsDDC: [DisplayDescriptor] = []
        var nativeIDs: [UInt32] = []
        var withoutDDC: [UInt32] = []
        for descriptor in found {
            let runtime = runtimes[descriptor.id] ?? Runtime(id: descriptor.id)
            runtime.key = descriptor.key
            runtimes[descriptor.id] = runtime
            runtime.resetControl()
            var entry = ControlledDisplay(
                id: descriptor.id, name: descriptor.name, isBuiltIn: descriptor.isBuiltIn, backend: .none,
                isProbing: true, brightness: known[descriptor.id]?.brightness ?? 1
            )
            if native.canChangeBrightness(of: descriptor.id) {
                entry.backend = .appleNative
                installNativeWriter(runtime)
                nativeIDs.append(descriptor.id)
            } else if descriptor.isBuiltIn {
                withoutDDC.append(descriptor.id)
            } else {
                needsDDC.append(descriptor)
            }
            next.append(entry)
        }
        displays = next
        hasLoaded = true
        IslandDisplaysPageSizing.displayCount = next.count

        for id in withoutDDC { settleWithoutDDC(id) }
        for id in nativeIDs { readNative(id, generation: current) }
        if !needsDDC.isEmpty { probeDDC(needsDDC, generation: current) }
    }

    /// Reads the values of the displays already known again (no new lookup).
    public func reloadValues() {
        guard !isPreview else { return }
        let current = generation
        for display in displays where !display.isProbing {
            guard let runtime = runtimes[display.id] else { continue }
            switch display.backend {
            case .appleNative:
                readNative(display.id, generation: current)
            case .ddc:
                guard let device = runtime.ddc else { continue }
                let id = display.id
                let epoch = runtime.epoch
                let hasVolume = display.volume != nil
                let hasInput = display.inputSource != nil
                begin()
                runtime.queue.async { [weak self] in
                    let brightness = device.read(VCPCode.brightness).fraction
                    let volume = hasVolume ? device.read(VCPCode.volume).fraction : nil
                    let input = hasInput ? Self.inputSource(from: device.read(VCPCode.inputSource)) : nil
                    Task { @MainActor in
                        self?.applyReload(
                            id: id, epoch: epoch, generation: current, brightness: brightness, volume: volume, input: input
                        )
                        self?.end()
                    }
                }
            case .gamma:
                let value = dimmer.value(for: display.id)
                update(display.id) { $0.brightness = value }
            case .none:
                break
            }
        }
    }

    // MARK: Changing values

    /// Sets a display's brightness, 0...1. While a slider is dragged pass `isFinal: false`; the value the drag ends on
    /// goes with `isFinal: true` and is sent without waiting for the interval.
    public func setBrightness(_ value: Double, for id: UInt32, isFinal: Bool = false) {
        guard let display = displays.first(where: { $0.id == id }), display.backend != .none, !display.isProbing else { return }
        let clamped = min(max(value, 0), 1)
        guard let runtime = runtimes[id] else {
            update(id) { $0.brightness = clamped }
            return
        }
        write(clamped, to: display, runtime: runtime, isFinal: isFinal)
        guard followsBuiltInDisplay, let source = builtInSource else { return }
        if isFollowingBuiltIn(display) {
            // The user's choice for this brightness of the built-in display: the curve learns it.
            var curve = preferences.syncCurve(forDisplayKey: runtime.key)
            curve.learn(source: source.brightness, target: clamped)
            preferences.setSyncCurve(curve, forDisplayKey: runtime.key)
            learnedDisplayIDs.insert(id)
            syncedAt[id] = source.brightness
        } else if source.id == id {
            // The built-in display moved by hand here: the others follow at once.
            applySourceBrightness(clamped, sourceID: id)
        }
    }

    private func write(_ value: Double, to display: ControlledDisplay, runtime: Runtime, isFinal: Bool) {
        update(display.id) { $0.brightness = value }
        runtime.epoch += 1
        runtime.brightnessWriter?.submit(value, isFinal: isFinal)
        // DDC and DisplayServices keep their value themselves; software dimming is gone once Zenith quits.
        if display.backend == .gamma, !runtime.key.isEmpty {
            preferences.setGammaBrightness(value, forDisplayKey: runtime.key)
        }
    }

    /// Sets a display's volume over DDC, 0...1. Does nothing for a display without it.
    public func setVolume(_ value: Double, for id: UInt32, isFinal: Bool = false) {
        guard let display = displays.first(where: { $0.id == id }), display.backend == .ddc, display.volume != nil else { return }
        let clamped = min(max(value, 0), 1)
        update(id) { $0.volume = clamped }
        guard let runtime = runtimes[id] else { return }
        runtime.epoch += 1
        runtime.volumeWriter?.submit(clamped, isFinal: isFinal)
    }

    /// Switches a monitor to another input over DDC (VCP 0x60). Does nothing for a display whose input was not read,
    /// or for the input it already shows. The picture of this Mac leaves that display (unless the Mac is also on the
    /// new input), so the caller asks first; coming back is up to the monitor's own buttons.
    public func selectInput(_ code: UInt8, for id: UInt32) {
        guard let display = displays.first(where: { $0.id == id }), display.backend == .ddc,
              let current = display.inputSource, current != code, code != 0,
              let runtime = runtimes[id], let device = runtime.ddc else { return }
        update(id) { $0.inputSource = code }
        runtime.epoch += 1
        begin()
        runtime.queue.async { [weak self] in
            device.write(VCPCode.inputSource, value: UInt16(code))
            Task { @MainActor in self?.end() }
        }
    }

    /// What a white-balance session (Match White) needs for this display: its DDC conversation and its queue. `nil`
    /// unless the display is controlled over DDC.
    public func whiteBalanceLink(for id: UInt32) -> DisplayWhiteBalanceLink? {
        guard let display = displays.first(where: { $0.id == id }), display.backend == .ddc, !display.isProbing,
              let runtime = runtimes[id], let device = runtime.ddc else { return nil }
        return DisplayWhiteBalanceLink(displayID: id, name: display.name, key: runtime.key, device: device, queue: runtime.queue)
    }

    /// Whether Zenith saved this display's colours before changing them (Settings offers "Restore Original").
    public func hasSavedWhiteBalance(for id: UInt32) -> Bool {
        guard let runtime = runtimes[id], !runtime.key.isEmpty else { return false }
        return preferences.whiteBalanceOriginal(forDisplayKey: runtime.key) != nil
    }

    nonisolated private static func inputSource(from result: DDCReadResult) -> UInt8? {
        guard case let .value(current, _) = result else { return nil }
        return DisplayInputSource.current(fromVCP: current)
    }

    /// Puts every dimmed display's own gamma table back (the app also does it when it quits).
    public func restoreGamma() {
        dimmer.restoreAll()
        for display in displays where display.backend == .gamma {
            update(display.id) { $0.brightness = 1 }
            if let key = runtimes[display.id]?.key, !key.isEmpty {
                preferences.setGammaBrightness(1, forDisplayKey: key)
            }
        }
    }

    // MARK: Following the built-in display

    /// The display the others follow: the built-in one, when it is on and DisplayServices controls it.
    public var builtInSource: ControlledDisplay? {
        displays.first { $0.isBuiltIn && $0.backend == .appleNative && !$0.isProbing }
    }

    /// Whether `display` follows the built-in display while following is on.
    public func isFollowingBuiltIn(_ display: ControlledDisplay) -> Bool {
        !display.isBuiltIn && display.backend != .none && !display.isProbing
    }

    /// Turns following on or off (remembered across launches). Turning it on looks for the displays if that has not
    /// happened yet.
    public func setFollowsBuiltInDisplay(_ follows: Bool) {
        guard !isPreview, follows != followsBuiltInDisplay else { return }
        followsBuiltInDisplay = follows
        preferences.brightnessSyncEnabled = follows
        syncedAt = [:]
        if follows {
            if !hasLoaded { refresh() }
            startSyncLoop()
        } else {
            syncTask?.cancel()
            syncTask = nil
        }
    }

    /// At launch: starts following if it was on when Zenith last ran.
    public func startFollowingIfEnabled() {
        guard !isPreview, followsBuiltInDisplay else { return }
        if !hasLoaded { refresh() }
        startSyncLoop()
    }

    /// Forgets what the user taught for this display: it goes back to the straight line at once.
    public func resetSyncCurve(for id: UInt32) {
        guard let runtime = runtimes[id], !runtime.key.isEmpty else { return }
        preferences.setSyncCurve(BrightnessSyncCurve(), forDisplayKey: runtime.key)
        learnedDisplayIDs.remove(id)
        syncedAt[id] = nil
        if let source = builtInSource { applySourceBrightness(source.brightness, sourceID: source.id) }
    }

    private func startSyncLoop() {
        guard syncTask == nil, syncInterval > 0 else { return }
        let interval = syncInterval
        syncTask = Task { [weak self] in
            var stillTicks = 0
            while !Task.isCancelled {
                guard let moved = await self?.syncTick() else { return }
                stillTicks = moved ? 0 : stillTicks + 1
                try? await Task.sleep(for: .seconds(stillTicks >= 10 ? interval * 3 : interval))
            }
        }
    }

    /// Reads the built-in display's brightness and moves the external displays to match. Returns whether anything
    /// changed. Reads nothing without a built-in display or anything to follow it.
    @discardableResult
    func syncTick() async -> Bool {
        guard followsBuiltInDisplay, let source = builtInSource, let runtime = runtimes[source.id],
              displays.contains(where: isFollowingBuiltIn) else { return false }
        let native = native
        let id = source.id
        let value: Double? = await withCheckedContinuation { continuation in
            runtime.queue.async { continuation.resume(returning: native.brightness(of: id)) }
        }
        guard let value, followsBuiltInDisplay else { return false }
        return applySourceBrightness(value, sourceID: id)
    }

    @discardableResult
    private func applySourceBrightness(_ value: Double, sourceID: UInt32) -> Bool {
        var changed = false
        if let source = displays.first(where: { $0.id == sourceID }), abs(source.brightness - value) >= 0.004 {
            update(sourceID) { $0.brightness = value }
            changed = true
        }
        for display in displays where isFollowingBuiltIn(display) {
            guard let runtime = runtimes[display.id] else { continue }
            if let last = syncedAt[display.id], abs(last - value) < 0.004 { continue }
            syncedAt[display.id] = value
            let target = preferences.syncCurve(forDisplayKey: runtime.key).target(forSource: value)
            guard abs(target - display.brightness) >= 0.005 else { continue }
            write(target, to: display, runtime: runtime, isFinal: true)
            changed = true
        }
        return changed
    }

    // MARK: Probing

    private func installNativeWriter(_ runtime: Runtime) {
        let native = native
        let id = runtime.id
        runtime.brightnessWriter = CoalescedWriter(queue: runtime.queue, minInterval: 0) { value in
            native.setBrightness(value, of: id)
        }
    }

    private func installGammaWriter(_ runtime: Runtime) {
        let dimmer = dimmer
        let id = runtime.id
        runtime.brightnessWriter = CoalescedWriter(queue: runtime.queue, minInterval: 0) { value in
            dimmer.setBrightness(value, for: id)
        }
    }

    private func installDDCWriters(_ runtime: Runtime, device: DDCDevice) {
        let brightnessMaximum = Double(runtime.ddcBrightnessMaximum)
        let volumeMaximum = Double(runtime.ddcVolumeMaximum)
        runtime.brightnessWriter = CoalescedWriter(queue: runtime.queue, minInterval: writeInterval) { value in
            device.write(VCPCode.brightness, value: UInt16((value * brightnessMaximum).rounded()))
        }
        runtime.volumeWriter = CoalescedWriter(queue: runtime.queue, minInterval: writeInterval) { value in
            device.write(VCPCode.volume, value: UInt16((value * volumeMaximum).rounded()))
        }
    }

    private func readNative(_ id: UInt32, generation current: Int) {
        guard let runtime = runtimes[id] else { return }
        let native = native
        let epoch = runtime.epoch
        begin()
        runtime.queue.async { [weak self] in
            let value = native.brightness(of: id)
            Task { @MainActor in
                self?.finishNativeRead(id: id, epoch: epoch, generation: current, value: value)
                self?.end()
            }
        }
    }

    private func finishNativeRead(id: UInt32, epoch: Int, generation current: Int, value: Double?) {
        guard current == generation, let runtime = runtimes[id] else { return }
        guard let value else {
            settleWithoutDDC(id)
            return
        }
        let keepsUserValue = runtime.epoch != epoch
        update(id) {
            $0.isProbing = false
            if !keepsUserValue { $0.brightness = value }
        }
    }

    private func probeDDC(_ descriptors: [DisplayDescriptor], generation current: Int) {
        let inventory = inventory
        begin()
        inventoryQueue.async { [weak self] in
            let links = inventory.ddcLinks(for: descriptors)
            Task { @MainActor in
                self?.startDDCReads(descriptors: descriptors, links: links, generation: current)
                self?.end()
            }
        }
    }

    private struct DDCProbe: Sendable {
        let device: DDCDevice
        let brightness: DDCReadResult
        let volume: DDCReadResult
        let input: UInt8?
    }

    private func startDDCReads(descriptors: [DisplayDescriptor], links: [UInt32: DDCLink], generation current: Int) {
        guard current == generation else { return }
        for descriptor in descriptors {
            guard let runtime = runtimes[descriptor.id], let link = links[descriptor.id] else {
                settleWithoutDDC(descriptor.id)
                continue
            }
            let chip = chipMemory[descriptor.key] ?? link.initialChip
            let device = DDCDevice(transport: link.transport, initialChip: chip, timing: timing)
            let epoch = runtime.epoch
            begin()
            runtime.queue.async { [weak self] in
                let brightness = device.read(VCPCode.brightness)
                // Volume only from a display that answers brightness: the chip is settled by then.
                let volume = brightness.fraction == nil ? DDCReadResult.failed : device.read(VCPCode.volume)
                let input = brightness.fraction == nil ? nil : Self.inputSource(from: device.read(VCPCode.inputSource))
                let probe = DDCProbe(device: device, brightness: brightness, volume: volume, input: input)
                Task { @MainActor in
                    self?.finishDDCProbe(descriptor: descriptor, epoch: epoch, generation: current, probe: probe)
                    self?.end()
                }
            }
        }
    }

    private func finishDDCProbe(descriptor: DisplayDescriptor, epoch: Int, generation current: Int, probe: DDCProbe) {
        guard current == generation, let runtime = runtimes[descriptor.id] else { return }
        guard case let .value(_, maximum) = probe.brightness, let fraction = probe.brightness.fraction, maximum > 0 else {
            settleWithoutDDC(descriptor.id)
            return
        }
        if probe.device.isChipConfirmed { chipMemory[descriptor.key] = probe.device.chip }
        runtime.ddc = probe.device
        runtime.ddcBrightnessMaximum = maximum
        if case let .value(_, volumeMaximum) = probe.volume, volumeMaximum > 0 { runtime.ddcVolumeMaximum = volumeMaximum }
        installDDCWriters(runtime, device: probe.device)
        let keepsUserValue = runtime.epoch != epoch
        update(descriptor.id) {
            $0.backend = .ddc
            $0.isProbing = false
            if !keepsUserValue { $0.brightness = fraction }
            $0.volume = probe.volume.fraction
            $0.inputSource = probe.input
            $0.inputSources = nil
        }
        if probe.input != nil { loadInputList(descriptor: descriptor, device: probe.device, generation: current) }
    }

    /// Reads which inputs the monitor lists (its capabilities string, about a second), after the values the page
    /// shows first, on the display's own queue. Remembered per display for the rest of the launch.
    private func loadInputList(descriptor: DisplayDescriptor, device: DDCDevice, generation current: Int) {
        if let known = inputListMemory[descriptor.key] {
            update(descriptor.id) { $0.inputSources = known.isEmpty ? nil : known }
            return
        }
        guard let runtime = runtimes[descriptor.id] else { return }
        begin()
        runtime.queue.async { [weak self] in
            let listed = device.readCapabilities().flatMap(DisplayInputSource.parseCapabilities)
            Task { @MainActor in
                self?.finishInputList(descriptor: descriptor, generation: current, listed: listed)
                self?.end()
            }
        }
    }

    private func finishInputList(descriptor: DisplayDescriptor, generation current: Int, listed: [UInt8]?) {
        inputListMemory[descriptor.key] = listed ?? []
        guard current == generation else { return }
        update(descriptor.id) { $0.inputSources = listed }
    }

    private func applyReload(id: UInt32, epoch: Int, generation current: Int, brightness: Double?, volume: Double?, input: UInt8?) {
        guard current == generation, let runtime = runtimes[id], runtime.epoch == epoch else { return }
        update(id) {
            if let brightness { $0.brightness = brightness }
            if let volume, $0.volume != nil { $0.volume = volume }
            if let input, $0.inputSource != nil { $0.inputSource = input }
        }
    }

    /// The display has no usable DisplayServices or DDC control: dim it in software if it has a gamma table.
    private func settleWithoutDDC(_ id: UInt32) {
        guard let runtime = runtimes[id] else { return }
        runtime.resetControl()
        let backend = DisplayBackendPolicy.choose(nativeCanChange: false, ddcBrightnessReadable: false, gammaAvailable: dimmer.isAvailable(for: id))
        if backend == .gamma {
            installGammaWriter(runtime)
            if !dimmer.dimmedDisplays.contains(id), let saved = preferences.gammaBrightness(forDisplayKey: runtime.key) {
                // Dimmed when Zenith last ran, or before this monitor was unplugged.
                dimmer.setBrightness(saved, for: id)
            } else {
                dimmer.reapply(id)
            }
        }
        let value = backend == .gamma ? dimmer.value(for: id) : 1
        update(id) {
            $0.backend = backend
            $0.isProbing = false
            $0.volume = nil
            $0.inputSource = nil
            $0.inputSources = nil
            $0.brightness = value
        }
    }

    private func update(_ id: UInt32, _ change: (inout ControlledDisplay) -> Void) {
        guard let index = displays.firstIndex(where: { $0.id == id }) else { return }
        var copy = displays[index]
        change(&copy)
        if copy != displays[index] { displays[index] = copy }
    }

    // MARK: Waiting (tests)

    private func begin() { pendingOperations += 1 }
    private func end() { pendingOperations -= 1 }

    /// Returns once every lookup, read and write started so far is done.
    func waitUntilIdle() async {
        while pendingOperations > 0 {
            try? await Task.sleep(for: .milliseconds(2))
        }
        for runtime in Array(runtimes.values) {
            await runtime.brightnessWriter?.flush()
            await runtime.volumeWriter?.flush()
        }
    }
}
