import AppKit
import CoreGraphics
import Observation
import Foundation
import ZenithDisplayPrivate
import ZenithFoundation

/// Presets for virtual HiDPI displays.
public enum VirtualDisplayResolution: String, CaseIterable, Identifiable, Sendable {
    case fourK = "4K UHD (3840 × 2160)"
    case fiveK = "5K UHD (5120 × 2880)"
    case twoK = "2K QHD (2560 × 1440)"

    public var id: String { rawValue }

    public var width: Int {
        switch self {
        case .fourK: return 3840
        case .fiveK: return 5120
        case .twoK: return 2560
        }
    }

    public var height: Int {
        switch self {
        case .fourK: return 2160
        case .fiveK: return 2880
        case .twoK: return 1440
        }
    }

    public var descriptionTitle: String {
        switch self {
        case .fourK: return String(localized: "4K UHD (3840 × 2160)")
        case .fiveK: return String(localized: "5K UHD (5120 × 2880)")
        case .twoK: return String(localized: "2K QHD (2560 × 1440)")
        }
    }
}

/// Seam protocol for virtual display management, allowing hermetic unit testing.
@MainActor
public protocol VirtualDisplayManaging: Sendable {
    var isSupported: Bool { get }
    func createVirtualDisplay(name: String, width: Int, height: Int, refreshRate: Double, hiDPI: Bool) -> UInt32?
    func destroyVirtualDisplay()
    /// Why the last `createVirtualDisplay` returned nil (English, from the system layer), if known.
    var lastFailureReason: String? { get }
}

extension VirtualDisplayManaging {
    public var lastFailureReason: String? { nil }
}

/// The real one: `CGVirtualDisplay` through the typed Objective-C bridge in `ZenithDisplayPrivate`. (It used to be
/// called through the Objective-C runtime from Swift, with hand-written function types and manual retain counts;
/// on macOS 26 that never produced a display, and it said nothing about why.)
@MainActor
public final class SystemVirtualDisplayManager: VirtualDisplayManaging {
    private var bridge: ZenithVirtualDisplayBridge?

    public init() {}

    /// Also needs Zenith to run as an app bundle: from `.build/debug/Zenith` the window server hands out a display
    /// ID but never brings the display online (seen on macOS 26/27; the same code from Zenith.app works at once).
    public var isSupported: Bool {
        ZenithVirtualDisplayBridge.isSupported() && Bundle.main.bundleURL.pathExtension == "app"
    }

    public var lastFailureReason: String? {
        ZenithVirtualDisplayBridge.lastFailureReason
    }

    public func createVirtualDisplay(name: String, width: Int, height: Int, refreshRate: Double, hiDPI: Bool) -> UInt32? {
        destroyVirtualDisplay()
        // A new serial each time: macOS remembers display arrangements and mirroring per display identity for the
        // session, and re-applied a mirroring onto a later virtual display that was not up, which blacked out the monitor.
        guard width > 0, height > 0,
              let made = ZenithVirtualDisplayBridge(
                name: name, width: UInt(width), height: UInt(height), refreshRate: refreshRate, hiDPI: hiDPI,
                vendorID: VirtualDisplayIdentity.vendorID, productID: VirtualDisplayIdentity.productID,
                serialNumber: UInt32.random(in: 0x1000...0x7FFF_FFFF)
              ) else { return nil }
        bridge = made
        return made.displayID != 0 ? made.displayID : nil
    }

    public func destroyVirtualDisplay() {
        bridge?.destroy()
        bridge = nil
    }
}

/// How Zenith's virtual display identifies itself, so the display lists can leave it out.
public enum VirtualDisplayIdentity {
    public static let vendorID: UInt32 = 0x3456
    public static let productID: UInt32 = 0x1234
}

extension DisplayDescriptor {
    /// Zenith's own virtual display: never a display to pick, control or show it on.
    public var isZenithVirtualDisplay: Bool {
        vendor == VirtualDisplayIdentity.vendorID && model == VirtualDisplayIdentity.productID
    }
}

extension VirtualDisplayResolution {
    /// The preset for a monitor of this many pixels: twice its width when there is one (1920 → 4K, 2560 → 5K),
    /// else the smallest that is at least twice as wide, else the largest.
    public static func matching(pixelWidth: Int) -> VirtualDisplayResolution {
        let wanted = pixelWidth * 2
        let sorted = allCases.sorted { $0.width < $1.width }
        return sorted.first { $0.width >= wanted } ?? sorted.last ?? .fourK
    }
}

/// Mirroring between displays, the part of the virtual display that makes it worth having: the external display
/// shows what is drawn on the virtual one. Tests use a fake.
public protocol DisplayMirroring: Sendable {
    @MainActor func isOnline(_ display: UInt32) -> Bool
    /// Asks for `display` to show what `master` shows, for this login session only. Returns the `CGError` raw value
    /// (0 when the request was accepted). macOS applies it a moment later: see `isMirroring`.
    @MainActor func mirror(_ display: UInt32, of master: UInt32) -> Int32
    /// Whether `display` now shows `master`.
    @MainActor func isMirroring(_ display: UInt32, of master: UInt32) -> Bool
    @MainActor func stopMirroring(_ display: UInt32)
    /// One line on what macOS reports about these displays, for the log when something does not work.
    @MainActor func diagnostics(_ displays: [UInt32]) -> String
    /// The display `display` mirrors, or 0.
    @MainActor func master(of display: UInt32) -> UInt32
}

extension DisplayMirroring {
    @MainActor public func diagnostics(_ displays: [UInt32]) -> String { "" }
    @MainActor public func master(of display: UInt32) -> UInt32 { 0 }
}

/// `CGConfigureDisplayMirrorOfDisplay` in a `.forSession` configuration: nothing is written to the user's display
/// preferences, and when Zenith quits (the virtual display goes with the process) macOS puts the display back.
public struct SystemDisplayMirroring: DisplayMirroring {
    public init() {}

    /// Online, active and with a display mode: only then has the window server really made the display. Mirroring an
    /// external display onto one that is not (macOS accepts the request) turns the external display black.
    @MainActor
    public func isOnline(_ display: UInt32) -> Bool {
        Self.onlineIDs().contains(display) && CGDisplayIsActive(display) != 0 && CGDisplayCopyDisplayMode(display) != nil
    }

    @MainActor
    public func diagnostics(_ displays: [UInt32]) -> String {
        let each = displays.map { id -> String in
            let mode = CGDisplayCopyDisplayMode(id)
            let size = mode.map { "\($0.width)x\($0.height) px \($0.pixelWidth)x\($0.pixelHeight)" } ?? "no mode"
            return "\(id): online \(CGDisplayIsOnline(id)) active \(CGDisplayIsActive(id)) asleep \(CGDisplayIsAsleep(id)) "
                + "mirrors \(CGDisplayMirrorsDisplay(id)) inMirrorSet \(CGDisplayIsInMirrorSet(id)) \(size)"
        }
        return "online list \(Self.onlineIDs()) active list \(Self.activeIDs()) screens \(NSScreen.screens.count); "
            + each.joined(separator: "; ")
    }

    private static func onlineIDs() -> [UInt32] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private static func activeIDs() -> [UInt32] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    @MainActor
    public func mirror(_ display: UInt32, of master: UInt32) -> Int32 {
        let result = configure(display, master: master)
        ZenithLog.logger(.displays).notice("mirror display \(display, privacy: .public) of virtual display \(master, privacy: .public): CGError \(result, privacy: .public)")
        return result
    }

    @MainActor
    public func isMirroring(_ display: UInt32, of master: UInt32) -> Bool {
        CGDisplayMirrorsDisplay(display) == master
    }

    @MainActor
    public func master(of display: UInt32) -> UInt32 {
        CGDisplayMirrorsDisplay(display)
    }

    /// Always asks, whatever the display reports: a mirroring onto a display that is gone may not show in its state.
    @MainActor
    public func stopMirroring(_ display: UInt32) {
        let result = configure(display, master: kCGNullDirectDisplay)
        ZenithLog.logger(.displays).notice("stop mirroring display \(display, privacy: .public): CGError \(result, privacy: .public)")
    }

    private func configure(_ display: UInt32, master: UInt32) -> Int32 {
        var config: CGDisplayConfigRef?
        let begin = CGBeginDisplayConfiguration(&config)
        guard begin == .success, let config else { return begin.rawValue }
        let set = CGConfigureDisplayMirrorOfDisplay(config, display, master)
        guard set == .success else {
            CGCancelDisplayConfiguration(config)
            return set.rawValue
        }
        return CGCompleteDisplayConfiguration(config, .forSession).rawValue
    }
}

/// The virtual HiDPI display (Phase 3): macOS draws everything at twice the resolution on a virtual display, and the
/// external display it is meant for mirrors it, so a 1080p monitor shows text drawn at 4K and scaled down, which is
/// what makes it smooth. A virtual display on its own did nothing for the monitor (it was an extra, invisible screen
/// windows could get lost on), so the virtual display exists only while its external display is connected: it is
/// made when that display appears and removed when it leaves, and it goes with Zenith's process.
@MainActor
@Observable
public final class VirtualDisplayService {
    public static let shared = VirtualDisplayService(observesDisplayChanges: true)

    public static let virtualDisplayName = "Zenith Virtual HiDPI Display"

    public private(set) var isActive: Bool = false
    public private(set) var displayID: UInt32 = 0
    /// The external display showing the virtual one, once mirroring took.
    public private(set) var mirroredDisplayID: UInt32 = 0
    /// On, but the display it is for is not connected.
    public private(set) var isWaitingForDisplay: Bool = false
    /// Why the last attempt failed, for Settings; nil after a success.
    public private(set) var errorMessage: String?
    public var resolution: VirtualDisplayResolution {
        didSet { preferences.virtualDisplayResolution = resolution }
    }

    private let manager: any VirtualDisplayManaging
    private let mirroring: any DisplayMirroring
    private let inventory: any DisplayInventory
    private let preferences: DisplayPreferences
    private let mirrorAttempts: Int
    private let mirrorRetryDelay: Duration
    @ObservationIgnored
    private var screenObserver: NSObjectProtocol?
    /// The display asked to mirror the virtual one, applied or not yet: what `teardown` puts back.
    @ObservationIgnored
    private var requestedMirrorID: UInt32 = 0
    /// The attempt to mirror that is under way (the new display takes a moment to come online); tests await it.
    @ObservationIgnored
    public private(set) var pendingMirror: Task<Void, Never>?

    public init(
        manager: any VirtualDisplayManaging = SystemVirtualDisplayManager(),
        mirroring: any DisplayMirroring = SystemDisplayMirroring(),
        inventory: any DisplayInventory = SystemDisplayInventory(),
        preferences: DisplayPreferences = .shared,
        mirrorAttempts: Int = 30,
        mirrorRetryDelay: Duration = .milliseconds(200),
        observesDisplayChanges: Bool = false
    ) {
        self.manager = manager
        self.mirroring = mirroring
        self.inventory = inventory
        self.preferences = preferences
        self.mirrorAttempts = max(1, mirrorAttempts)
        self.mirrorRetryDelay = mirrorRetryDelay
        self.resolution = preferences.virtualDisplayResolution
        if observesDisplayChanges {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDisplaysChanged() }
            }
        }
    }

    public var isSupported: Bool {
        manager.isSupported
    }

    /// External displays the virtual display can be shown on.
    public func candidateDisplays() -> [DisplayDescriptor] {
        inventory.onlineDisplays().filter { !$0.isBuiltIn && !$0.isZenithVirtualDisplay }
    }

    /// The display it is (or would be) shown on: the one picked before if it is connected, else the only external one.
    public func targetDisplay() -> DisplayDescriptor? {
        let candidates = candidateDisplays()
        if let key = targetDisplayKey, let saved = candidates.first(where: { $0.key == key }) {
            return saved
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    /// The key of the display picked last, connected or not.
    public var targetDisplayKey: String? {
        access(keyPath: \.targetDisplayKey)
        return preferences.virtualDisplayTargetKey
    }

    /// At launch: the virtual display lives only as long as the process, so one that was on when Zenith last ran
    /// (and not turned off) is made again, at the resolution it had, when its display is connected.
    @discardableResult
    public func restoreAtLaunch() -> Bool {
        repairOrphanedMirroring()
        guard preferences.virtualDisplayEnabled, !isActive else { return false }
        guard let target = targetDisplay() else {
            isWaitingForDisplay = true
            return false
        }
        return create(for: target)
    }

    /// Turns it on for `target` (or the remembered / only external display) and remembers that it is on.
    @discardableResult
    public func start(on target: DisplayDescriptor? = nil) -> Bool {
        guard let target = target ?? targetDisplay() else {
            errorMessage = candidateDisplays().isEmpty
                ? String(localized: "Connect an external display first.")
                : String(localized: "Choose the display to show it on first.")
            return false
        }
        withMutation(keyPath: \.targetDisplayKey) { preferences.virtualDisplayTargetKey = target.key }
        if isActive { teardown() }
        let started = create(for: target)
        if started { preferences.virtualDisplayEnabled = true }
        return started
    }

    /// Picks the display to show it on without turning it on.
    public func select(_ target: DisplayDescriptor) {
        withMutation(keyPath: \.targetDisplayKey) { preferences.virtualDisplayTargetKey = target.key }
        errorMessage = nil
    }

    /// Turns the virtual display off and remembers that (quitting Zenith removes it too, but leaves it remembered).
    public func stop() {
        preferences.virtualDisplayEnabled = false
        isWaitingForDisplay = false
        errorMessage = nil
        teardown()
        repairOrphanedMirroring()
    }

    /// An external display left mirroring a display that no longer exists (Zenith quit or crashed while it mirrored
    /// the virtual one: the mirroring is per login session, the virtual display per process) shows nothing at all.
    /// Put any such display back on its own. Displays that mirror a real, online display are left alone.
    public func repairOrphanedMirroring() {
        for display in candidateDisplays() {
            let master = mirroring.master(of: display.id)
            guard master != 0, master != displayID || !isActive, !mirroring.isOnline(master) else { continue }
            ZenithLog.logger(.displays).notice("display \(display.id, privacy: .public) mirrors display \(master, privacy: .public), which is gone: putting it back")
            mirroring.stopMirroring(display.id)
        }
    }

    public func toggle() {
        if isActive || isWaitingForDisplay {
            stop()
        } else {
            start()
        }
    }

    /// The displays changed (one connected or left, or mirroring itself took): remove the virtual display when its
    /// external display is gone, so it never sits there alone, and bring it back when that display returns.
    public func handleDisplaysChanged() {
        guard preferences.virtualDisplayEnabled else { return }
        if isActive {
            let shownOn = mirroredDisplayID
            if shownOn != 0, !mirroring.isOnline(shownOn) {
                teardown()
                isWaitingForDisplay = true
            }
        } else if let target = targetDisplay() {
            _ = create(for: target)
        } else {
            isWaitingForDisplay = true
        }
    }

    // MARK: - Private

    private func create(for target: DisplayDescriptor) -> Bool {
        guard manager.isSupported else {
            errorMessage = String(localized: "This Mac does not offer virtual displays.")
            return false
        }
        guard let id = manager.createVirtualDisplay(
            name: Self.virtualDisplayName,
            width: resolution.width,
            height: resolution.height,
            refreshRate: 60.0,
            hiDPI: true
        ) else {
            let reason = manager.lastFailureReason.map { " (\($0))" } ?? ""
            errorMessage = String(localized: "macOS did not create the virtual display.") + reason
            return false
        }
        displayID = id
        isActive = true
        isWaitingForDisplay = false
        errorMessage = nil
        attachMirror(target: target.id, name: target.name, virtualID: id)
        return true
    }

    /// The new display comes online a moment after it is made, and macOS applies a mirroring request a moment after
    /// accepting it. So: wait for the display, ask once (again only if refused), then wait for the mirroring to show.
    /// (The first version asked and checked in the same instant, saw nothing yet, asked again and again, and gave up.)
    /// If it never shows, remove the display rather than leave an invisible screen behind, and turn the feature off.
    private func attachMirror(target: UInt32, name: String, virtualID: UInt32) {
        pendingMirror?.cancel()
        let attempts = mirrorAttempts, delay = mirrorRetryDelay
        pendingMirror = Task { @MainActor [weak self] in
            var requested = false
            var lastError: Int32 = 0
            for attempt in 0..<attempts {
                guard let self, !Task.isCancelled, self.displayID == virtualID else { return }
                if attempt == 0 || attempt == attempts / 2 {
                    let diagnostics = self.mirroring.diagnostics([virtualID, target])
                    ZenithLog.logger(.displays).notice("virtual display \(virtualID, privacy: .public), attempt \(attempt, privacy: .public): \(diagnostics, privacy: .public)")
                }
                // Never ask before the virtual display is really there: macOS accepts mirroring onto a display the
                // window server never made, and the external display goes black (it happened).
                // macOS can re-apply a mirroring it remembers onto a display that is not up yet (seen: the LG in a
                // mirror set with a virtual display that never came online, before Zenith asked anything). That is a
                // black monitor: stop at once instead of waiting out the attempts.
                if !requested, self.mirroring.master(of: target) == virtualID, !self.mirroring.isOnline(virtualID) {
                    ZenithLog.logger(.displays).error("display \(target, privacy: .public) was put in a mirror set with virtual display \(virtualID, privacy: .public), which is not up")
                    break
                }
                if !requested, self.mirroring.isOnline(virtualID) {
                    lastError = self.mirroring.mirror(target, of: virtualID)
                    requested = lastError == 0
                    if requested { self.requestedMirrorID = target }
                }
                if requested, self.mirroring.isMirroring(target, of: virtualID) {
                    self.mirroredDisplayID = target
                    self.pendingMirror = nil
                    return
                }
                if attempt < attempts - 1 { try? await Task.sleep(for: delay) }
            }
            guard let self, !Task.isCancelled, self.displayID == virtualID else { return }
            let step: String
            if requested {
                step = "macOS accepted the mirroring but did not apply it"
            } else if lastError != 0 {
                step = "macOS refused the mirroring, CGError \(lastError)"
            } else {
                step = "the virtual display did not come online"
            }
            let diagnostics = self.mirroring.diagnostics([virtualID, target])
            ZenithLog.logger(.displays).error("virtual display: \(step, privacy: .public). \(diagnostics, privacy: .public)")
            self.pendingMirror = nil
            self.teardown()
            // Off, not waiting: removing the display is itself a display change, and trying again on it would loop.
            self.preferences.virtualDisplayEnabled = false
            self.errorMessage = String(localized: "Could not show the virtual display on \(name).") + " (\(step))"
        }
    }

    private func teardown() {
        pendingMirror?.cancel()
        pendingMirror = nil
        guard isActive else { return }
        defer { repairOrphanedMirroring() }
        if requestedMirrorID != 0 { mirroring.stopMirroring(requestedMirrorID) }
        requestedMirrorID = 0
        manager.destroyVirtualDisplay()
        mirroredDisplayID = 0
        displayID = 0
        isActive = false
    }
}
