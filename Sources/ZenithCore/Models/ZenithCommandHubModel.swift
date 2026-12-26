import Foundation
import Combine
import Darwin

/// Supported quick action item IDs in the Zenith Command Hub action list.
public enum ZenithHubAction: String, CaseIterable, Sendable {
    case area = "area"
    case screen = "screen"
    case record = "record"
    case ocr = "ocr"
    case clipboard = "clipboard"
    case cleaning = "cleaning"

    public var title: String {
        switch self {
        case .area: return String(localized: "Capture Area")
        case .screen: return String(localized: "Capture Screen")
        case .record: return String(localized: "Record Screen")
        case .ocr: return String(localized: "Copy Text")
        case .clipboard: return String(localized: "Clipboard")
        case .cleaning: return String(localized: "Cleaning Mode")
        }
    }

    /// What the action does, for tooltips and VoiceOver.
    public var detail: String {
        switch self {
        case .area: return String(localized: "Capture part of the screen and annotate it")
        case .screen: return String(localized: "Capture the whole screen and annotate it")
        case .record: return String(localized: "Record the screen")
        case .ocr: return String(localized: "Select an area and copy its text, QR code or barcode")
        case .clipboard: return String(localized: "Open clipboard history")
        case .cleaning: return String(localized: "Block the keyboard and trackpad for a moment to wipe them")
        }
    }

    public var icon: String {
        switch self {
        case .area: return "crop"
        case .screen: return "macwindow"
        case .record: return "record.circle"
        case .ocr: return "text.viewfinder"
        case .clipboard: return "list.clipboard"
        case .cleaning: return "keyboard"
        }
    }

    /// The built-in shortcut. The one to show is `SettingsStore.effectiveHotkey(for: hotKeyId)`, which the user may
    /// have changed in Settings → Shortcuts.
    public var shortcut: String {
        switch self {
        case .area: return "⌘⇧2"
        case .screen: return "⌘⇧1"
        case .record: return HotKeyDefinition.defaultRecordScreen.keyEquivalent
        case .ocr: return HotKeyDefinition.defaultOCR.keyEquivalent
        case .clipboard: return HotKeyDefinition.defaultClipboard.keyEquivalent
        case .cleaning: return HotKeyDefinition.defaultCleaningMode.keyEquivalent
        }
    }

    /// The identifier of the global shortcut that runs the same action.
    public var hotKeyId: String {
        switch self {
        case .area: return HotKeyDefinition.captureAreaId
        case .screen: return HotKeyDefinition.captureFullscreenId
        case .record: return HotKeyDefinition.recordScreenId
        case .ocr: return HotKeyDefinition.captureOCRId
        case .clipboard: return HotKeyDefinition.clipboardToggleId
        case .cleaning: return HotKeyDefinition.cleaningModeId
        }
    }

    public var keywords: [String] {
        switch self {
        case .area:
            return ["area", "capture", "snip", "snipping", "crop", "selection", "region", "box", "partial"]
        case .screen:
            return ["screen", "capture", "fullscreen", "full", "window", "display", "monitor", "screenshot", "desktop", "whole"]
        case .record:
            return ["record", "recording", "video", "movie", "screencast", "gif", "capture", "screen"]
        case .ocr:
            return ["ocr", "text", "recognize", "recognise", "read", "extract", "qr", "barcode", "vision"]
        case .clipboard:
            return ["clipboard", "history", "paste", "clips", "pasteboard"]
        case .cleaning:
            return ["cleaning", "clean", "wipe", "keyboard", "trackpad", "block", "lock", "dust"]
        }
    }

    /// Evaluates if the action matches a search query string.
    public func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return true }

        let titleLower = title.lowercased()
        let rawLower = rawValue.lowercased()

        if titleLower.contains(trimmed) || rawLower.contains(trimmed) {
            return true
        }

        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return true }

        let allTerms = [titleLower, rawLower] + keywords
        return tokens.allSatisfy { token in
            allTerms.contains { term in
                term.contains(token) || token.contains(term)
            }
        }
    }
}

/// State controller for hover states, active search query, and selections in Zenith Command Hub.
/// What a Boost managed to do.
public struct BoostResult: Sendable, Equatable {
    public let flushedDNS: Bool
    /// How much smaller Zenith's own memory footprint got (its caches and malloc pages), measured before and after.
    /// Boost does not free other apps' memory, and the notice never says it did.
    public let releasedBytes: Int64

    /// Less than this is noise (a footprint moves by itself), so it is not announced.
    public static let minimumReportedBytes: Int64 = 1_000_000

    public init(flushedDNS: Bool, releasedBytes: Int64 = 0) {
        self.flushedDNS = flushedDNS
        self.releasedBytes = releasedBytes
    }

    /// The notice after a Boost: what really happened, in one line (the island shows one).
    public var message: String {
        if releasedBytes >= Self.minimumReportedBytes {
            let size = HardwareTelemetryService.formatBytes(releasedBytes)
            return flushedDNS
                ? String(localized: "Zenith released \(size), DNS flushed")
                : String(localized: "Zenith released \(size) of memory")
        }
        return flushedDNS
            ? String(localized: "Caches cleared, DNS flushed")
            : String(localized: "Caches cleared; DNS flush needs admin")
    }

    /// Zenith's own physical footprint right now, the number Activity Monitor calls Memory. 0 if the kernel does not say.
    public static func currentFootprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }
}

@MainActor
public final class ZenithCommandHubState: ObservableObject {
    public static let shared = ZenithCommandHubState()

    @Published public var searchText: String = ""
    @Published public var hoveredActionId: String? = nil
    @Published public var hoveredClipId: UUID? = nil
    @Published public var hoveredProcessId: Int? = nil
    @Published public var hoveredFooterId: String? = nil
    @Published public var quickLookItem: ClipboardItem? = nil
    @Published public var presentationID: UUID = UUID()
    @Published public var hardwareSnapshot: HardwareSnapshot = HardwareSnapshot()
    @Published public var showTopHogs: Bool = true
    /// The island's Tools tab has the hub's launch buttons (capture, clipboard, Clean, Boost…), so the hub leaves
    /// them out. Read when the hub is shown (`refreshLaunchButtonPlacement`), not observed: the island's state
    /// changes with every hover and every second of a playing track.
    @Published public private(set) var launchButtonsOnIsland: Bool = false

    private let optimizer: SystemOptimizerService

    /// Where a refresh gets its numbers. The real machine by default; screenshots and tests supply made-up ones.
    public var snapshotProvider: @Sendable () -> HardwareSnapshot = { HardwareTelemetryService.shared.fetchSnapshot() }

    /// How a process is asked to quit, and whether it could be. A polite SIGTERM by default; tests substitute a recorder.
    public var processTerminator: @Sendable (Int) -> Bool = { HardwareTelemetryService.shared.killProcess(pid: $0, force: false) }

    public init(optimizer: SystemOptimizerService = .shared) {
        self.optimizer = optimizer
    }

    public var filteredTopHogs: [ProcessTelemetry] {
        let allHogs = hardwareSnapshot.cpu.topHogs
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty || query == "/boost" || query == "boost" {
            return Array(allHogs.prefix(5))
        }
        let matched = allHogs.filter { hog in
            hog.name.lowercased().contains(query) ||
            hog.command.lowercased().contains(query) ||
            String(hog.pid).contains(query)
        }
        return Array(matched.prefix(5))
    }

    public func refreshHardwareSnapshot(sync: Bool = false) {
        let provider = snapshotProvider
        if sync {
            hardwareSnapshot = provider()
            return
        }
        Task.detached(priority: .utility) { [weak self] in
            let snapshot = provider()
            await MainActor.run { [weak self] in
                self?.hardwareSnapshot = snapshot
            }
        }
    }

    /// True when the island can be opened on a Tools tab right now. Not while a full-screen app has hidden it: the
    /// hub is then the only place the buttons can be.
    public static func launchButtonsAreOnIsland(isEnabled: Bool, showsToolsTab: Bool, isHiddenForFullscreen: Bool) -> Bool {
        isEnabled && showsToolsTab && !isHiddenForFullscreen
    }

    public func refreshLaunchButtonPlacement(island: ZenithIslandState = .shared) {
        let onIsland = Self.launchButtonsAreOnIsland(
            isEnabled: island.isEnabled,
            showsToolsTab: island.showsToolsTab,
            isHiddenForFullscreen: island.isHiddenForFullscreen
        )
        if onIsland != launchButtonsOnIsland { launchButtonsOnIsland = onIsland }
    }

    /// Whether the hub draws its grid of quick actions: always while the island does not have them, and for a
    /// search either way, so typing a name and pressing Return still runs an action.
    public func showsActionGrid(query: String) -> Bool {
        !launchButtonsOnIsland || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func toggleTopHogs() {
        showTopHogs.toggle()
        refreshHardwareSnapshot(sync: true)
    }

    /// - Returns: Whether the process could be asked to quit.
    @discardableResult
    public func killProcess(pid: Int) -> Bool {
        let wasAsked = processTerminator(pid)
        refreshHardwareSnapshot(sync: true)
        return wasAsked
    }

    public enum TerminationOutcome: Equatable, Sendable {
        /// The user said no in the confirmation; nothing was sent.
        case declined
        /// The process was asked to quit. It may still stay open.
        case asked
        /// It could not be asked: macOS or Zenith's own safety check does not allow it (a system process, another
        /// user's), or it had already quit.
        case refused
    }

    /// What the confirmation says before a process is asked to quit.
    public func terminationConfirmation(for process: ProcessTelemetry) -> (title: String, message: String, actionTitle: String) {
        (
            title: String(localized: "Quit \(process.name)?"),
            message: String(localized: "Zenith will ask \(process.name) (PID \(String(process.pid))) to quit. Anything in it that is not saved may be lost."),
            actionTitle: String(localized: "Quit")
        )
    }

    /// Asks `confirm` first and quits the process only if it says yes. Every way of quitting an app from the hub (the
    /// button, ⌘1–⌘4) goes through here; nothing quits an app without being asked.
    @discardableResult
    public func terminate(_ process: ProcessTelemetry, confirm: @MainActor (String, String, String) -> Bool) -> TerminationOutcome {
        let text = terminationConfirmation(for: process)
        guard confirm(text.title, text.message, text.actionTitle) else { return .declined }
        return killProcess(pid: process.pid) ? .asked : .refused
    }

    /// Performs a full system and memory boost: flushes DNS, purges zombie processes,
    /// releases thumbnail cache, and triggers Darwin VM malloc pressure relief.
    /// Frees Zenith's own caches and memory, refreshes Quick Look, flushes DNS and nudges zombie processes, and says
    /// which of it happened: the DNS responder can only be reset by an administrator, and the notice used to claim
    /// a flush that had failed.
    @discardableResult
    public func boostSystem() async -> BoostResult {
        let footprintBefore = BoostResult.currentFootprint()
        ImageThumbnailService.shared.clearCache()
        malloc_zone_pressure_relief(nil, 0)
        HardwareTelemetryService.shared.invalidateProcessCache()
        refreshHardwareSnapshot(sync: true)

        let optimizer = self.optimizer
        let flushedDNS = await Task.detached(priority: .utility) { () -> Bool in
            _ = try? optimizer.execute(taskId: .quickLookCacheRefresh)
            let flushed = (try? optimizer.execute(taskId: .dnsCacheFlush)) != nil
            _ = try? optimizer.execute(taskId: .zombieProcessCleanup)
            return flushed
        }.value
        refreshHardwareSnapshot(sync: true)
        malloc_zone_pressure_relief(nil, 0)
        let released = max(0, footprintBefore - BoostResult.currentFootprint())
        return BoostResult(flushedDNS: flushedDNS, releasedBytes: released)
    }

    public func setSearchText(_ text: String) {
        searchText = text
    }

    public func setHoveredAction(_ id: String?) {
        hoveredActionId = id
    }

    public func clearHoveredAction(ifCurrent id: String) {
        if hoveredActionId == id {
            hoveredActionId = nil
        }
    }

    public func setHoveredClip(_ id: UUID?) {
        hoveredClipId = id
    }

    public func clearHoveredClip(ifCurrent id: UUID) {
        if hoveredClipId == id {
            hoveredClipId = nil
        }
    }

    public func setHoveredProcess(_ id: Int?) {
        hoveredProcessId = id
    }

    public func clearHoveredProcess(ifCurrent id: Int) {
        if hoveredProcessId == id {
            hoveredProcessId = nil
        }
    }

    public func setHoveredFooter(_ id: String?) {
        hoveredFooterId = id
    }

    public func clearHoveredFooter(ifCurrent id: String) {
        if hoveredFooterId == id {
            hoveredFooterId = nil
        }
    }

    public func reset() {
        searchText = ""
        hoveredActionId = nil
        hoveredClipId = nil
        hoveredProcessId = nil
        hoveredFooterId = nil
        quickLookItem = nil
        presentationID = UUID()
    }
}
