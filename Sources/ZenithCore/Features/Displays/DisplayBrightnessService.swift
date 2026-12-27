import AppKit
import Foundation
import Observation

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
/// (lid closed, a desktop Mac) nothing is changed, and the loop ends until the displays are looked at again.
@MainActor
@Observable
public final class DisplayBrightnessService {
    public static let shared = DisplayBrightnessService()

    public private(set) var displays: [ControlledDisplay] = []
    /// Whether the displays have been looked for once.
    public private(set) var hasLoaded = false
    /// External displays follow the built-in display's brightness.
    public internal(set) var followsBuiltInDisplay = false
    /// External displays whose curve the user has taught (the Reset button shows for them).
    public internal(set) var learnedDisplayIDs: Set<UInt32> = []

    /// DDC commands per second while a slider is dragged: one every tenth of a second.
    public static let ddcWriteInterval: TimeInterval = 0.1

    final class Runtime {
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

    let inventory: any DisplayInventory
    let native: any DisplayServicesControlling
    let dimmer: GammaDimmer
    let timing: DDCTiming
    let writeInterval: TimeInterval
    let inventoryQueue = DispatchQueue(label: "app.zenith.display.inventory", qos: .userInitiated)
    let preferences: DisplayPreferences
    let isPreview: Bool

    @ObservationIgnored
    var runtimes: [UInt32: Runtime] = [:]
    @ObservationIgnored
    var generation = 0
    @ObservationIgnored
    private var pendingOperations = 0
    @ObservationIgnored
    var chipMemory: [String: UInt8] = [:]
    /// Per `DisplayDescriptor.key`, the inputs its capabilities listed (empty: it listed none), read once per launch.
    @ObservationIgnored
    var inputListMemory: [String: [UInt8]] = [:]
    @ObservationIgnored
    private var screenObserver: NSObjectProtocol?
    @ObservationIgnored
    private var refreshTask: Task<Void, Never>?
    let syncInterval: TimeInterval
    @ObservationIgnored
    var isSystemVisible = true
    @ObservationIgnored
    var syncTask: Task<Void, Never>?
    /// Per external display, the built-in brightness its value was last derived from.
    @ObservationIgnored
    var syncedAt: [UInt32: Double] = [:]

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
        inventory = InertDisplayInventory()
        native = InertDisplayServices()
        dimmer = GammaDimmer(control: InertGamma())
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
        // There may be something to follow now.
        if followsBuiltInDisplay { startSyncLoop() }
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

    func write(_ value: Double, to display: ControlledDisplay, runtime: Runtime, isFinal: Bool) {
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

    nonisolated static func inputSource(from result: DDCReadResult) -> UInt8? {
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

    func update(_ id: UInt32, _ change: (inout ControlledDisplay) -> Void) {
        guard let index = displays.firstIndex(where: { $0.id == id }) else { return }
        var copy = displays[index]
        change(&copy)
        if copy != displays[index] { displays[index] = copy }
    }

    // MARK: Waiting (tests)

    func begin() { pendingOperations += 1 }
    func end() { pendingOperations -= 1 }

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
