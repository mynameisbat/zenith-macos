import Foundation
import Observation
import ZenithFoundation

/// Service managing system junk scanning, disk space calculation, and safe cleanup operations.
@MainActor
@Observable
public final class SystemCleanerService {
    public static let shared = SystemCleanerService()

    public var isScanning: Bool = false
    public var isCleaning: Bool = false
    public var showCleanConfirmation: Bool = false
    public var categories: [JunkCategory] = []
    public var diskInfo: DiskSpaceInfo? = nil
    public var memoryTelemetry: SystemMemoryTelemetry? = nil
    public var isOptimizingMemory: Bool = false
    public var lastFreedBytes: Int64? = nil
    public var statusMessage: String? = nil
    /// Names of the items the last clean could not remove, in full or in part (permission, an app holding them).
    /// Kept apart from `statusMessage`, which the re-scan after a clean overwrites.
    public private(set) var lastFailedItemNames: [String] = []

    private let homeOverride: String?
    /// Runs the cache flushes of `optimizeMemory` (tests pass a recording runner).
    let commandRunner: SystemCommandRunner
    private let whitelist: CleanerWhitelistService
    /// The user's list as it was when the results were last held against it.
    @ObservationIgnored private var checkedList: [[String]] = []

    /// - Parameters:
    ///   - homeDirectory: The home directory to scan and clean; the current user's when `nil`.
    ///   - commandRunner: Runs `qlmanage` and `dscacheutil` for `optimizeMemory`.
    ///   - whitelist: The user's list of things to keep.
    public init(
        homeDirectory: String? = nil,
        commandRunner: @escaping SystemCommandRunner = SystemCommand.processRunner,
        whitelist: CleanerWhitelistService = .shared
    ) {
        self.homeOverride = homeDirectory
        self.commandRunner = commandRunner
        self.whitelist = whitelist
        refreshDiskSpace()
        refreshMemoryTelemetry()
    }

    public var totalJunkSize: Int64 {
        categories.reduce(0) { $0 + $1.totalSize }
    }

    /// The selected items, without any that repeat or lie inside another selected item. Deleting the outer folder
    /// already removes the inner one, so counting both inflated the size, and the "freed" figure, by the overlap (the
    /// Chrome cache is in "Browser Caches" and again inside "Application Caches" as part of `Caches/Google`).
    public var effectiveSelectedItems: [JunkItem] {
        Self.withoutOverlaps(categories.flatMap { $0.items.filter(\.isSelected) })
    }

    nonisolated static func withoutOverlaps(_ items: [JunkItem]) -> [JunkItem] {
        let paths = items.map { ($0.path as NSString).standardizingPath }
        var seen = Set<String>()
        var kept: [JunkItem] = []
        for (item, path) in zip(items, paths) {
            let isInsideAnother = paths.contains { other in other != path && path.hasPrefix(other + "/") }
            if !isInsideAnother, seen.insert(path).inserted { kept.append(item) }
        }
        return kept
    }

    public var selectedJunkSize: Int64 {
        effectiveSelectedItems.reduce(0) { $0 + $1.size }
    }

    public var totalItemCount: Int {
        categories.reduce(0) { $0 + $1.items.count }
    }

    public var selectedItemCount: Int {
        effectiveSelectedItems.count
    }

    public var formattedTotalJunkSize: String {
        Self.formatBytes(totalJunkSize)
    }

    public var formattedSelectedJunkSize: String {
        Self.formatBytes(selectedJunkSize)
    }

    public var formatSelectedSize: String {
        Self.formatBytes(selectedJunkSize)
    }

    /// What a clean would permanently delete, category by category and with the largest items named, for
    /// confirmation dialogs.
    public var selectionSummary: String {
        let effectiveIDs = Set(effectiveSelectedItems.map(\.id))
        return categories
            .compactMap { category -> String? in
                let items = category.items.filter { effectiveIDs.contains($0.id) }.sorted { $0.size > $1.size }
                guard !items.isEmpty else { return nil }
                let names = items.map(\.name)
                let shown = names.prefix(4).joined(separator: ", ")
                let more = names.count > 4 ? String(localized: " and \(names.count - 4) more") : ""
                return "• \(category.title) — \(Self.formatBytes(items.reduce(0) { $0 + $1.size })): \(shown)\(more)"
            }
            .joined(separator: "\n")
    }

    // MARK: - Scanning Logic

    /// - Parameter priority: The priority of the detached task that walks the disk. A scheduled scan passes a low one
    ///   (`CleanerScanScheduler`); a scan the user asked for keeps `.userInitiated`.
    public func scan(priority: TaskPriority = .userInitiated) async {
        guard !isScanning && !isCleaning else { return }
        isScanning = true
        statusMessage = String(localized: "Analyzing system storage...")

        refreshDiskSpace()

        let homeOverride = self.homeOverride
        checkedList = userList
        // What the user protects is not offered. While their list cannot be read that would be everything: then the scan
        // shows what it finds, and `cleanSelected` and the views say what is wrong.
        let whitelist = self.whitelist.problem == nil ? self.whitelist : nil
        let scannedCategories = await Task.detached(priority: priority) {
            SystemJunkScanner.scan(home: homeOverride, whitelist: whitelist)
        }.value

        self.categories = scannedCategories
        self.isScanning = false
        self.statusMessage = foundMessage
    }

    private var foundMessage: String {
        String(localized: "Found \(categories.count) categories • \(Self.formatBytes(totalJunkSize)) cleanable")
    }

    private var userList: [[String]] { [whitelist.allPaths, whitelist.allBundleIds] }

    /// Takes out of the results what the user has put on their list since the scan: the list is a file they edit while
    /// Zenith shows what it found. Only takes away, so a tick they removed stays removed, as it would not after a scan.
    public func leaveOutProtectedItems() {
        guard !isScanning, !isCleaning, whitelist.problem == nil, userList != checkedList else { return }
        checkedList = userList
        let remaining = categories.compactMap { category -> JunkCategory? in
            var category = category
            category.items.removeAll { whitelist.protectsRemoval(of: $0.path) }
            category.isSelected = category.items.contains(where: \.isSelected)
            return category.items.isEmpty ? nil : category
        }
        guard remaining != categories else { return }
        categories = remaining
        statusMessage = foundMessage
    }

    // MARK: - Cleaning Logic

    public func cleanSelected() async -> Int64 {
        guard !isCleaning && selectedJunkSize > 0 else { return 0 }
        // Every item would be refused one by one, and the result would read as a clean that found nothing to free.
        if let problem = whitelist.problem {
            lastFailedItemNames = []
            statusMessage = problem.message
            return 0
        }
        isCleaning = true
        statusMessage = String(localized: "Cleaning selected items...")

        let itemsToDelete = effectiveSelectedItems
        let homeOverride = self.homeOverride
        let whitelist = self.whitelist

        let outcome = await Task.detached(priority: .userInitiated) {
            SystemJunkRemover.remove(itemsToDelete, home: homeOverride, whitelist: whitelist)
        }.value
        let freed = outcome.freed
        self.lastFailedItemNames = outcome.failed

        self.lastFreedBytes = freed
        self.isCleaning = false
        self.statusMessage = outcome.failed.isEmpty
            ? String(localized: "Successfully freed \(Self.formatBytes(freed))!")
            : String(localized: "Freed \(Self.formatBytes(freed)); \(outcome.failed.count) could not be removed.")

        if freed > 0 {
            SystemCleaningHistoryTracker.shared.record(
                operationName: "System Caches & Junk",
                bytesFreed: freed,
                itemCount: itemsToDelete.count
            )
        }

        // Re-scan to update remaining sizes
        await scan()
        return freed
    }

    // MARK: - Category & Item Toggles

    public func toggleCategory(id: String) {
        guard let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[idx].isSelected.toggle()
        let newState = categories[idx].isSelected
        for i in 0..<categories[idx].items.count {
            categories[idx].items[i].isSelected = newState
        }
    }

    public func toggleCategoryExpansion(id: String) {
        guard let idx = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[idx].isExpanded.toggle()
    }

    public func toggleItem(categoryId: String, itemId: UUID) {
        guard let catIdx = categories.firstIndex(where: { $0.id == categoryId }) else { return }
        guard let itemIdx = categories[catIdx].items.firstIndex(where: { $0.id == itemId }) else { return }

        categories[catIdx].items[itemIdx].isSelected.toggle()
        // If any item is selected, keep category selected
        categories[catIdx].isSelected = categories[catIdx].items.contains(where: \.isSelected)
    }

    /// Selects all cleaning categories and items.
    public func selectAll() {
        setAllSelected(true)
    }

    /// Deselects all cleaning categories and items (Clean Code N7, F3).
    public func deselectAll() {
        setAllSelected(false)
    }

    /// Selects or deselects all items (backwards-compatible facade).
    public func selectAll(_ select: Bool) {
        setAllSelected(select)
    }

    private func setAllSelected(_ isSelected: Bool) {
        for i in 0..<categories.count {
            categories[i].isSelected = isSelected
            for j in 0..<categories[i].items.count {
                categories[i].items[j].isSelected = isSelected
            }
        }
    }

    // MARK: - Byte Formatting Utility

    /// Binary units (1 KB = 1024 B), with the decimal separator of `locale` (the user's region by default).
    nonisolated public static func formatBytes(_ bytes: Int64, locale: Locale = .autoupdatingCurrent) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 {
            return "\(LocalizedNumber.decimal(kb, fractionDigits: 1, locale: locale)) KB"
        }
        let mb = kb / 1024.0
        if mb < 1024 {
            return "\(LocalizedNumber.decimal(mb, fractionDigits: 1, locale: locale)) MB"
        }
        let gb = mb / 1024.0
        return "\(LocalizedNumber.decimal(gb, fractionDigits: 2, locale: locale)) GB"
    }
}
