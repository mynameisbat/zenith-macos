import Foundation
import AppKit
import CoreGraphics
import Observation
import Synchronization

// MARK: - Clipboard Store

/// Concurrency-safe history store managing historical clipboard items.
/// `@Observable` but not main-actor: the pasteboard monitor adds from its own queue. A change is stored at once and
/// announced on the main thread.
@Observable
public final class ClipboardStore: Sendable {
    public static let shared = ClipboardStore(startsPrivacyFeatures: true)

    private struct State {
        /// Newest first.
        var items: [ClipboardItem]
        var searchQuery = ""
        var capacityOverride: Int?
        var soundService: (any SoundServiceProtocol)?
        var removalHandler: (@Sendable ([UUID]) -> Void)?
    }

    @ObservationIgnored private let state: Mutex<State>

    private let pasteboardService: PasteboardServiceProtocol

    private let settingsStore: SettingsStore

    /// Plays the copy sound when something new is copied (the app sets `AudioFeedbackManager.shared`; tests leave it
    /// nil, so they stay silent). Zenith's own pasteboard writes never reach `ingest`, so pasting does not also "copy".
    public var soundService: SoundServiceProtocol? {
        get { state.withLock { $0.soundService } }
        set { state.withLock { $0.soundService = newValue } }
    }

    /// Told which items left the history (deleted, cleared or evicted), at once and on the writer's thread, so that
    /// whatever was decoded from them is dropped with them. One owner: the clipboard strip.
    public var removalHandler: (@Sendable ([UUID]) -> Void)? {
        get { state.withLock { $0.removalHandler } }
        set { state.withLock { $0.removalHandler = newValue } }
    }

    private let maxTotalBytes: Int

    private let searchEngine = FuzzySearchEngine()

    /// The app's store also starts the clipboard privacy features (ignored apps, link cleaning, auto-clear) when it
    /// starts monitoring. Off for every other store, so tests never touch the real clipboard or session.
    private let startsPrivacyFeatures: Bool

    // MARK: - Initializers

    public init(
        pasteboardService: PasteboardServiceProtocol = PasteboardMonitor.shared,
        settingsStore: SettingsStore = .shared,
        initialItems: [ClipboardItem] = [],
        maxTotalBytes: Int = ClipboardLimits.maxTotalBytes,
        startsPrivacyFeatures: Bool = false
    ) {
        self.pasteboardService = pasteboardService
        self.settingsStore = settingsStore
        self.maxTotalBytes = maxTotalBytes
        self.state = Mutex(State(items: initialItems))
        self.startsPrivacyFeatures = startsPrivacyFeatures
    }

    /// Convenience initializer for unit tests with a fixed capacity limit.
    ///
    /// It gets a private pasteboard: restoring an item from a store built this way must never overwrite
    /// the user's real clipboard.
    public convenience init(capacity: Int, maxTotalBytes: Int = ClipboardLimits.maxTotalBytes) {
        self.init(
            pasteboardService: PasteboardMonitor(pasteboard: NSPasteboard.withUniqueName()),
            initialItems: [],
            maxTotalBytes: maxTotalBytes
        )
        state.withLock { $0.capacityOverride = capacity }
    }

    // MARK: - Observable Properties

    /// Ordered historical items (newest at index 0).
    public var items: [ClipboardItem] {
        get {
            access(keyPath: \.items)
            return state.withLock { $0.items }
        }
        set {
            mutateItems { $0.items = newValue }
            announce { $0.withMutation(keyPath: \.items) {} }
        }
    }

    /// Current search query string.
    public var searchQuery: String {
        get {
            access(keyPath: \.searchQuery)
            return state.withLock { $0.searchQuery }
        }
        set {
            state.withLock { $0.searchQuery = newValue }
            announce { $0.withMutation(keyPath: \.searchQuery) {} }
        }
    }

    /// Filtered items matching current search query.
    public var filteredItems: [ClipboardItem] {
        access(keyPath: \.items)
        access(keyPath: \.searchQuery)
        let (query, currentItems) = state.withLock { ($0.searchQuery, $0.items) }

        return searchEngine.search(query: query, in: currentItems)
    }

    /// Capacity bound currently in effect.
    public var capacity: Int {
        access(keyPath: \.capacity)
        return state.withLock { $0.capacityOverride } ?? settingsStore.historyLimit
    }

    // MARK: - Monitoring Control

    /// Connects to the pasteboard service and begins ingestion.
    public func startMonitoring() {
        if startsPrivacyFeatures, let monitor = pasteboardService as? PasteboardMonitor {
            Self.onMain {
                // Loading the settings pushes ignored apps and link cleaning into the monitor.
                _ = ClipboardPrivacySettings.shared
                ClipboardAutoClearController.shared.start(observing: monitor)
            }
        }
        pasteboardService.startMonitoring { [weak self] item in
            self?.ingest(item)
        }
    }

    /// Stops monitoring the pasteboard service.
    public func stopMonitoring() {
        pasteboardService.stopMonitoring()
        if startsPrivacyFeatures, let monitor = pasteboardService as? PasteboardMonitor {
            Self.onMain {
                ClipboardAutoClearController.shared.stop(observing: monitor)
            }
        }
    }

    private static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { work() }
        } else {
            DispatchQueue.main.async { work() }
        }
    }

    // MARK: - Ingestion & Mutation

    /// Ingests a new clipboard item with deduplication and capacity eviction.
    public func add(_ item: ClipboardItem) {
        let historyLimit = settingsStore.historyLimit
        mutateItems { state in
            // 1. Consecutive deduplication: update timestamp of front item
            if let first = state.items.first, first.payload == item.payload {
                state.items[0] = ClipboardItem(
                    id: first.id,
                    timestamp: Date(),
                    itemType: first.itemType,
                    payload: first.payload,
                    previewText: first.previewText,
                    byteSize: first.byteSize,
                    isPinned: first.isPinned,
                    sourceBundleID: item.sourceBundleID ?? first.sourceBundleID
                )
                return
            }

            // 2. Non-consecutive duplicate: promote existing entry to front
            if let existingIndex = state.items.firstIndex(where: { $0.payload == item.payload }) {
                let existing = state.items.remove(at: existingIndex)
                let promoted = ClipboardItem(
                    id: existing.id,
                    timestamp: Date(),
                    itemType: existing.itemType,
                    payload: existing.payload,
                    previewText: existing.previewText,
                    byteSize: existing.byteSize,
                    isPinned: existing.isPinned,
                    sourceBundleID: item.sourceBundleID ?? existing.sourceBundleID
                )
                state.items.insert(promoted, at: 0)
                enforceCapacity(&state, historyLimit: historyLimit, preserveFrontItem: true)
                return
            }

            // 3. New item insertion at front
            state.items.insert(item, at: 0)

            // 4. FIFO capacity eviction protecting newly added item at index 0
            enforceCapacity(&state, historyLimit: historyLimit, preserveFrontItem: true)
        }
        announceItems()
    }

    /// Takes in what the user just copied (the pasteboard monitor calls this): adds it and plays the copy sound.
    public func ingest(_ item: ClipboardItem) {
        add(item)
        soundService?.playNewCopySound()
    }

    /// Restores a historical item to the system pasteboard.
    public func copyItemToPasteboard(_ item: ClipboardItem) {
        pasteboardService.copyItemToPasteboard(item)
    }

    /// Writes an image to the system pasteboard.
    public func writeImageToPasteboard(_ image: CGImage) {
        pasteboardService.writeImageToPasteboard(image)
    }

    /// Selects an item from history, updates its timestamp to front, and restores to pasteboard.
    /// `variant` writes it as plain text or as a cleaned link instead; the item in the history keeps its content.
    public func selectAndRestoreItem(_ item: ClipboardItem, variant: ClipboardPasteVariant = .original) {
        state.withLock { state in
            guard let index = state.items.firstIndex(where: { $0.id == item.id }) else { return }
            let existing = state.items.remove(at: index)
            let bumped = ClipboardItem(
                id: existing.id,
                timestamp: Date(),
                itemType: existing.itemType,
                payload: existing.payload,
                previewText: existing.previewText,
                byteSize: existing.byteSize,
                isPinned: existing.isPinned,
                sourceBundleID: existing.sourceBundleID
            )
            state.items.insert(bumped, at: 0)
        }
        announceItems()
        pasteboardService.copyItemToPasteboard(item.pasteboardItem(for: variant) ?? item)
    }

    /// Toggles the pinned status of an item.
    public func togglePin(id: UUID) {
        state.withLock { state in
            if let index = state.items.firstIndex(where: { $0.id == id }) {
                state.items[index].isPinned.toggle()
            }
        }
        announceItems()
    }

    /// Explicitly sets the pinned status of an item.
    public func setPinned(id: UUID, isPinned: Bool) {
        state.withLock { state in
            if let index = state.items.firstIndex(where: { $0.id == id }) {
                state.items[index].isPinned = isPinned
            }
        }
        announceItems()
    }

    /// Removes a specific item from history.
    public func removeItem(id: UUID) {
        mutateItems { $0.items.removeAll(where: { $0.id == id }) }
        announceItems()
    }

    /// Semantic alias for `removeItem(id:)`.
    public func removeItem(by id: UUID) {
        removeItem(id: id)
    }

    /// Removes all unpinned items while strictly preserving pinned favorites.
    public func clearUnpinnedHistory() {
        mutateItems { $0.items.removeAll(where: { !$0.isPinned }) }
        announceItems()
    }

    /// Purges all items from history, including pinned items.
    public func clearAllHistory() {
        mutateItems { $0.items.removeAll() }
        announceItems()
    }

    /// Clears history items.
    /// - Parameter includePinned: If false, pinned items remain; if true, all items are purged.
    public func clearHistory(includePinned: Bool = false) {
        if includePinned {
            clearAllHistory()
        } else {
            clearUnpinnedHistory()
        }
    }

    /// Clears unpinned history items (convenience alias).
    public func clear() {
        clearUnpinnedHistory()
    }

    /// Dynamically updates the capacity limit and triggers FIFO eviction of excess unpinned items.
    public func updateCapacity(_ newCapacity: Int) {
        let historyLimit = settingsStore.historyLimit
        mutateItems { state in
            state.capacityOverride = newCapacity
            enforceCapacity(&state, historyLimit: historyLimit, preserveFrontItem: false)
        }
        announce {
            $0.withMutation(keyPath: \.capacity) {}
            $0.withMutation(keyPath: \.items) {}
        }
    }

    /// Public capacity enforcement trigger.
    public func enforceCapacityLimit() {
        let historyLimit = settingsStore.historyLimit
        mutateItems { enforceCapacity(&$0, historyLimit: historyLimit, preserveFrontItem: false) }
        announceItems()
    }

    // MARK: - Private Helpers

    /// A change that may drop items: reports the dropped ones to `removalHandler` after the lock is let go.
    private func mutateItems(_ change: (inout State) -> Void) {
        let (removed, handler) = state.withLock { state -> ([UUID], (@Sendable ([UUID]) -> Void)?) in
            guard let handler = state.removalHandler else {
                change(&state)
                return ([], nil)
            }
            let before = state.items.map(\.id)
            change(&state)
            let after = Set(state.items.map(\.id))
            return (before.filter { !after.contains($0) }, handler)
        }
        if !removed.isEmpty { handler?(removed) }
    }

    /// Call with the Mutex held (`state` is what it guards); `historyLimit` is read before taking it.
    private func enforceCapacity(_ state: inout State, historyLimit: Int, preserveFrontItem: Bool) {
        let currentCap = state.capacityOverride ?? historyLimit
        let minIndex = preserveFrontItem ? 1 : 0

        if state.items.count > currentCap {
            var index = state.items.count - 1
            while state.items.count > currentCap && index >= minIndex {
                if !state.items[index].isPinned {
                    state.items.remove(at: index)
                }
                index -= 1
            }
        }

        // Then the memory budget: oldest unpinned items go first, and the newest item always stays.
        var totalBytes = state.items.reduce(0) { $0 + $1.byteSize }
        var index = state.items.count - 1
        while totalBytes > maxTotalBytes && index >= minIndex {
            if !state.items[index].isPinned {
                totalBytes -= state.items[index].byteSize
                state.items.remove(at: index)
            }
            index -= 1
        }
    }

    private func announceItems() {
        announce { $0.withMutation(keyPath: \.items) {} }
    }

    /// At once on the main thread, else on its next turn; the value is already stored either way.
    private func announce(_ change: @escaping @Sendable (ClipboardStore) -> Void) {
        if Thread.isMainThread {
            change(self)
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                change(self)
            }
        }
    }
}
