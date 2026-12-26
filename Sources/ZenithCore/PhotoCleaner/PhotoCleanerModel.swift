import Combine
import CoreGraphics
import Foundation

package enum PhotoScreenshotAge: Int, CaseIterable, Sendable {
    case all = 0, over7 = 7, over30 = 30, over90 = 90, undated = -1
}

@MainActor
package final class PhotoCleanerModel: ObservableObject {
    package enum Page: CaseIterable {
        case overview, duplicates, similar, screenshots, blurry, large, content, videos, filters, comparison, history, settings
        package var isCatalog: Bool { [.screenshots, .blurry, .large, .content, .videos, .filters].contains(self) }
    }
    package enum PhotoAccessStatus { case authorized, limited, denied, unavailable }
    package enum Layer: Equatable { case grid, preview, compare, review, confirmation(PhotoRemovalScope) }
    package enum Phase { case ready, authorizing, scanning, stopping, cancelled, finished, failed, validating, removing }
    package enum Notice: Equatable {
        case denied, limited, inaccessible, changed, cache
        /// The user's list of protected items cannot be read, so no folder may be cleaned.
        case protectedList(CleanerWhitelistService.Problem)
    }
    package struct Source: Identifiable, Sendable {
        package let id: PhotoSourceID
        package let folder: URL?
    }
    package struct Summary {
        package var count = 0, unknown = 0, protected = 0, unverified = 0, errors = 0, skipped = 0
        package var bytes: Int64 = 0
    }
    package struct Section: Identifiable {
        package let scope: PhotoRemovalScope
        package var id: PhotoRemovalScope { scope }
        package let targets: [PhotoAsset]
        package var bytes: Int64 { targets.reduce(0) { photoTotal($0, $1.byteCount ?? 0) } }
    }
    package struct ImageTicket: Hashable {
        let session: UUID
        let id: PhotoAsset.ID
    }

    @Published package private(set) var automation: PhotoAutomation
    @Published package private(set) var access: [PhotoSourceID: PhotoAccessStatus] = [:]
    @Published package private(set) var cacheBytes: Int64?
    @Published package var confirmClearCache = false
    package var activity: PhotoActivity? { phase == .scanning ? PhotoActivity(progress) : nil }
    @Published package private(set) var page = Page.overview
    @Published package private(set) var layer = Layer.grid
    @Published package private(set) var phase = Phase.ready
    @Published package private(set) var notice: Notice?
    @Published package private(set) var progress: PhotoScanProgress?
    @Published package private(set) var sources: [Source] = []
    @Published package private(set) var groups: [PhotoGroup] = []
    @Published package private(set) var policy = PhotoSelectionPolicy(.init())
    @Published package private(set) var summary = Summary()
    @Published package private(set) var focus: PhotoAsset.ID?
    @Published package private(set) var comparison: PhotoSourceComparison?
    @Published package private(set) var sections: [Section] = []
    @Published package private(set) var unavailable = Set<PhotoAsset.ID>()
    @Published package private(set) var discarded = 0
    @Published package private(set) var session = UUID()

    @Published package private(set) var report: PhotoCleanupResult?
    @Published private var pending: PhotoCleanupPlan?
    package var approvalID: UUID? { pending?.id }
    package var canSubmit: Bool { writes != nil && pending != nil && !busy }
    @Published package private(set) var level = SimilarityLevel.balanced
    @Published package private(set) var suggestions = true
    @Published package private(set) var age = PhotoScreenshotAge.all
    @Published package private(set) var minimumBytes: Int64 = 10_000_000
    @Published package private(set) var browseItems: [PhotoAsset] = []
    package private(set) var browseBytes: Int64 = 0
    package var hasBlurScan: Bool { blur != nil }
    package var blurFailures: Int { blur?.failures ?? 0 }
    package var blurUncertain: Int { blur?.uncertain ?? 0 }
    @Published package private(set) var query = ""
    @Published package private(set) var category = PhotoContentCategory.all
    @Published package private(set) var filter = PhotoCatalogFilter()
    @Published package private(set) var duplicateVideos = false
    @Published package private(set) var videoMinimum: Int64 = 100_000_000
    @Published package var compareFromFiles = true
    @Published package var confirmClearHistory = false
    @Published package private(set) var history: [PhotoHistoryEntry] = []
    @Published package private(set) var historyFailed = false
    package private(set) var formats: [String] = []
    package private(set) var videoGroups: [PhotoGroup] = []
    private var unverifiedVideos = Set<PhotoAsset.ID>()
    private var videoPositions: [PhotoAsset.ID: Int] = [:]
    private var content: PhotoContentReport?
    package var hasContentScan: Bool { content != nil }
    package var contentFailures: Int { content?.failures ?? 0 }
    private var historyRequest = UUID()
    private var blur: PhotoBlurReport?
    private let calendar: Calendar
    package private(set) var scannedAt = Date()
    private var visual: VisualReport?
    private var visibleMatches: [Data: PhotoMatch] = [:]
    private var manualKeep: [Data: PhotoAsset.ID] = [:]
    private var exactGroups: [PhotoGroup] = []
    private let whitelist: CleanerWhitelistService
    private var exactPolicy = PhotoSelectionPolicy(.init())
    package var exactCount: Int { exactGroups.count }
    package var analyzedSimilar: Bool { visual != nil }
    package var skippedSimilar: Int { visual?.skipped ?? 0 }
    package var hasIgnored: Bool { visual?.ignored.isEmpty == false }
    package var reviewingGroups: Bool { page == .duplicates || page == .similar }
    package func match(_ group: PhotoGroup) -> PhotoMatch? { visibleMatches[group.id] }
    private var analyses: [PhotoAsset.ID: PhotoAnalysis] = [:]
    private var submission: PhotoSubmissionGate?
    private var cleanup: Task<PhotoCleanupResult?, Never>?
    private let writes: PhotoWriteAdapters?
    private var providers: [any PhotoSource] = []
    private var assets: [PhotoAsset.ID: PhotoAsset] = [:]
    private var positions: [PhotoAsset.ID: Int] = [:]
    private var returnFocus: PhotoAsset.ID?
    private var previewOrigin = Layer.grid
    private(set) var scanMetrics = PhotoDuplicateReport.Metrics()
    private var coordinator: PhotoScanCoordinator?
    private var run: PhotoScanRun?
    private let persistent: Bool

    package convenience init(persistent: Bool = false) { self.init(writes: nil, persistent: persistent) }

    package static func interactive() -> PhotoCleanerModel { .init(writes: .system, persistent: true, automation: .init(defaults: .standard)) }

    init(writes: PhotoWriteAdapters?, persistent: Bool = false, coordinator: PhotoScanCoordinator? = nil,
         calendar: Calendar = .current, automation: PhotoAutomation = .init(), whitelist: CleanerWhitelistService = .shared) {
        self.automation = automation
        self.whitelist = whitelist
        self.calendar = calendar
        self.coordinator = coordinator
        self.persistent = persistent
        self.writes = writes
    }

    package var busy: Bool { [.scanning, .stopping, .authorizing, .validating, .removing].contains(phase) }
    package var canScan: Bool { page != .history && page != .settings && !busy && !sources.isEmpty }
    package var hasLibrary: Bool { sources.contains { !$0.id.isFolder } }
    package var current: PhotoAsset? { focus.flatMap { assets[$0] } }
    package var currentGroup: PhotoGroup? { focus.flatMap { positions[$0] }.map { groups[$0] } }
    package func asset(_ id: PhotoAsset.ID) -> PhotoAsset? { assets[id] }
    package func keeper(_ group: PhotoGroup) -> PhotoAsset? {
        assets[policy.keeper(for: group.keeper) ?? group.keeper]
    }

    func replaceSources(_ new: [any PhotoSource], folders: [PhotoSourceID: URL] = [:]) {
        guard !busy else { return }
        resetResults()
        providers = new
        sources = new.map { Source(id: $0.id, folder: folders[$0.id]) }
    }

    private func resetResults() {
        discarded = policy.selected.count
        pending = nil
        analyses = [:]
        visual = nil
        blur = nil
        query = ""
        content = nil
        category = .all
        formats = []
        filter = .init()
        videoGroups = []
        unverifiedVideos = []
        videoPositions = [:]
        browseItems = []
        browseBytes = 0
        visibleMatches = [:]
        manualKeep = [:]
        exactGroups = []
        exactPolicy = PhotoSelectionPolicy(.init())
        session = UUID()
        phase = .ready
        layer = .grid
        focus = nil
        returnFocus = nil
        progress = nil
        notice = nil
        comparison = nil
        policy = PhotoSelectionPolicy(.init())
        groups = []
        assets = [:]
        positions = [:]
        sections = []
        unavailable = []
        scanMetrics = .init()
        summary = Summary()
    }

    package func addFolders(_ urls: [URL]) async {
        guard !busy, !urls.isEmpty else { return }
        let previous = phase
        phase = .authorizing
        let token = session
        var failed = false
        var added: [(FolderPhotoSource, URL)] = []
        for url in urls {
            let folder = await Task.detached { [whitelist] in try? FolderPhotoSource(root: url, whitelist: whitelist) }.value
            guard session == token else { return }
            guard let folder else { failed = true; continue }
            if !providers.contains(where: { $0.id == folder.id }) && !added.contains(where: { $0.0.id == folder.id }) {
                added.append((folder, url))
            }
        }
        if added.isEmpty { phase = previous }
        else {
            resetResults()
            for (folder, url) in added {
                sources.append(Source(id: folder.id, folder: url))
                providers.append(folder)
            }
        }
        if failed { notice = refused(.inaccessible) }
    }

    /// Why a folder or a photo in it was turned down: `reason`, unless it is the list of protected items, which turns
    /// down every one.
    private func refused(_ reason: Notice) -> Notice {
        whitelist.problem.map(Notice.protectedList) ?? reason
    }

    package func toggleLibrary() async {
        guard !busy else { return }
        if let library = sources.first(where: { !$0.id.isFolder }) {
            await remove(library.id)
            return
        }
        await addLibrary(PhotosLibrarySource.system())
    }

    func addLibrary(_ library: any PhotoSource & PhotoAccess) async {
        guard !busy, !hasLibrary else { return }
        let previous = phase
        phase = .authorizing
        let token = session
        let access = await library.requestAccess()
        guard session == token else { return }
        switch access {
        case .limited, .authorized:
            resetResults()
            sources.append(Source(id: library.id, folder: nil))
            providers.append(library)
            if case .limited = access { notice = .limited }
        default:
            phase = previous
            notice = .denied
        }
    }

    package func remove(_ id: PhotoSourceID) async {
        guard !busy, sources.contains(where: { $0.id == id }) else { return }
        resetResults()
        report = nil
        access[id] = nil
        automation.forget(id)
        sources.removeAll { $0.id == id }
        providers.removeAll { $0.id == id }
        phase = .authorizing
        let token = session
        await prepareCoordinator()
        let success = await coordinator?.forget(id) == true
        guard session == token else { return }
        phase = .ready
        if !success { notice = .cache }
        if page == .settings { await refreshSettings() }
    }

    private func prepareCoordinator() async {
        guard coordinator == nil else { return }
        let created = persistent ? await Task.detached { PhotoScanCoordinator.indexed() }.value : PhotoScanCoordinator()
        if coordinator == nil { coordinator = created }
    }

    package func refreshAccess(checkSelection: Bool = true) async {
        guard !busy else { return }
        let token = session
        for source in providers where !source.id.isFolder {
            let state = await source.authorization()
            guard token == session, !busy else { return }
            switch state {
            case .authorized: continue
            case let .limited(ids) where !assets.keys.contains(where: { $0.belongs(to: source.id) && !ids.contains($0) }):
                comparison?.markIncomplete(files: false)
                notice = .limited
            default:
                await remove(source.id)
                notice = .denied
                return
            }
        }
        // Focus and review can outlive a mounted volume. Never reuse a stale keeper after reactivation.
        var check = checkSelection ? policy.selected : []
        if let focus { check.insert(focus) }
        check.formUnion(check.compactMap { policy.keeper(for: $0) })
        var failed = Set<PhotoAsset.ID>()
        var offline = Set<PhotoSourceID>()
        for id in check.subtracting(unavailable) where id.scope == .files {
            guard token == session, !Task.isCancelled, !busy else { return }
            guard let item = assets[id], let source = providers.first(where: { item.sources.contains($0.id) }),
                  !offline.contains(source.id) else { continue }
            do { try await validate(item, from: source) }
            catch PhotoReadError.disconnected { offline.insert(source.id) }
            catch { failed.insert(id) }
        }
        guard token == session, !Task.isCancelled, !busy else { return }
        if !offline.isEmpty {
            for item in assets.values where !item.sources.isDisjoint(with: offline) { failed.insert(item.id) }
        }
        if !failed.isEmpty { markUnavailable(failed) }
        if page == .settings { await refreshSettings() }
    }

    private func validate(_ item: PhotoAsset, from source: any PhotoSource) async throws {
        let live = try await source.metadata(for: item.id)
        guard live.id == item.id, live.revision == item.revision,
              live.protections.isSubset(of: item.protections),
              live.byteCount == nil || live.byteCount == item.byteCount else { throw PhotoReadError.unavailable }
    }

    private func markUnavailable(_ lost: Set<PhotoAsset.ID>) {
        unavailable.formUnion(lost)
        if lost.contains(where: { $0.scope == .files }) { comparison?.markIncomplete(files: true) }
        if lost.contains(where: { $0.scope != .files }) { comparison?.markIncomplete(files: false) }
        if var report = comparison {
            for match in report.matches where !match.isDisjoint(with: lost) { report.unverified.formUnion(match) }
            report.matches.removeAll { !$0.isDisjoint(with: lost) }
            report.notFound.subtract(lost)
            report.unverified.formUnion(lost)
            comparison = report
        }
        for id in lost { content?.items[id] = nil }
        if page == .content { refreshCatalog() }
        policy.invalidate(lost)
        updateReview()
        notice = refused(.changed)
    }

    package func scan() async {
        guard canScan else { return }
        resetResults()
        phase = .scanning
        let token = session
        await prepareCoordinator()
        guard session == token, let coordinator else { return }
        guard phase == .scanning else { phase = .cancelled; return }
        do {
            let active = try await coordinator.start(sources: providers, similar: page == .similar, blur: page == .blurry,
                                                     content: page == .content, videos: page == .videos)
            guard session == token else { active.result.cancel(); return }
            run = active
            if phase == .stopping { active.result.cancel() }
            for await event in active.progress {
                guard session == token else { return }
                if phase == .scanning { progress = event }
            }
            let result = await active.result.value
            guard session == token else { return }
            run = nil
            progress = nil
            guard result.phase != .cancelled, phase != .stopping else { phase = .cancelled; return }
            install(result)
        } catch {
            if session == token { phase = .failed }
        }
    }

    private func install(_ result: PhotoScanResult) {
        var totals = Summary()
        let selection = PhotoSelectionPolicy(result)
        scanMetrics = result.duplicates.metrics
        totals.errors = result.summary.errors
        totals.skipped = result.summary.skipped
        totals.unverified = result.summary.unverified
        for item in result.assets {
            assets[item.id] = item
            totals.count += 1
            if let bytes = item.byteCount { totals.bytes = photoTotal(totals.bytes, bytes) }
            else { totals.unknown += 1 }
            if !item.protections.isEmpty || selection.ambiguous.contains(item.id) { totals.protected += 1 }
        }
        summary = totals
        analyses = result.duplicates.analyses
        content = result.content
        formats = Set(result.assets.compactMap(\.details.format)).sorted()
        if page == .videos {
            unverifiedVideos = result.unverified
            videoGroups = result.duplicates.groups
            for (index, group) in videoGroups.enumerated() {
                for item in group.members { videoPositions[item.id] = index }
            }
        } else {
            exactGroups = result.duplicates.groups
        }
        exactPolicy = selection
        visual = result.visual
        blur = result.blur
        scannedAt = result.scannedAt
        comparison = page == .videos ? nil : result.duplicates.comparison
        rebuildGroups()
        if result.failures.values.contains(.permissionDenied) { notice = refused(.denied) }
        else if !result.failures.isEmpty { notice = refused(.inaccessible) }
        else if !result.limited.isEmpty { notice = .limited }
        else if result.duplicates.cacheFailed { notice = .cache }
        phase = result.phase == .failed ? .failed : .finished
        if page == .overview && !groups.isEmpty { page = .duplicates }
    }

    private func rebuildGroups() {
        if !policy.selected.isEmpty { discarded = policy.selected.count }
        visibleMatches = [:]
        browseItems = []
        browseBytes = 0
        if page.isCatalog || page == .history || page == .settings {
            groups = []
            positions = [:]
            policy = PhotoSelectionPolicy(.init())
            updateReview()
            refreshCatalog()
            return
        }
        if page == .similar {
            let all = visual?.matches[level] ?? []
            let visible = all.filter { visual?.ignored.contains($0.signature) == false }
            visibleMatches = Dictionary(uniqueKeysWithValues: visible.map { ($0.group.id, $0) })
            groups = visible.map(\.group)
            policy = PhotoSelectionPolicy(similar: groups, evidence: visual?.evidence ?? [:], ambiguous: exactPolicy.ambiguous)
            for group in groups {
                if let id = manualKeep[group.id] { policy.keep(id) }
            }
        } else {
            groups = exactGroups
            policy = exactPolicy
        }
        policy.invalidate(unavailable)
        positions = [:]
        for (position, group) in groups.enumerated() {
            for asset in group.members { positions[asset.id] = position }
        }
        focus = groups.first?.members.first?.id
        updateReview()
    }

    package func setAge(_ value: PhotoScreenshotAge) {
        guard page == .screenshots, !busy, layer == .grid else { return }
        age = value
        refreshCatalog()
    }

    package func setMinimumBytes(_ value: Int64) {
        guard page == .large, !busy, layer == .grid, value > 0 else { return }
        minimumBytes = value
        refreshCatalog()
    }

    package func searchContent(_ text: String) {
        guard page == .content, !busy, layer == .grid else { return }
        query = text
        refreshCatalog()
    }

    package func selectContent(_ label: PhotoContentCategory) {
        guard page == .content, !busy, layer == .grid else { return }
        category = label
        refreshCatalog()
    }

    package func labels(for id: PhotoAsset.ID) -> [PhotoContentCategory] {
        PhotoContentCategory.allCases.filter { content?.items[id]?.labels.contains($0) == true }
    }

    package func removeLabel(_ label: PhotoContentCategory, from id: PhotoAsset.ID) {
        guard page == .content, layer == .grid, label == .documents || label == .receipts else { return }
        content?.items[id]?.labels.remove(label)
        refreshCatalog()
    }

    package func applyFilter(_ value: PhotoCatalogFilter) {
        guard page == .filters, !busy, layer == .grid, value.minimumBytes >= 0 else { return }
        filter = value
        refreshCatalog()
    }

    package func setVideoMinimum(_ value: Int64) {
        guard page == .videos, !busy, layer == .grid, value > 0 else { return }
        videoMinimum = value
        refreshCatalog()
    }

    package func showVideoDuplicates(_ value: Bool) {
        guard page == .videos, !busy, layer == .grid else { return }
        duplicateVideos = value
        refreshCatalog()
    }

    package func videoGroupNumber(_ id: PhotoAsset.ID) -> Int? { videoPositions[id].map { $0 + 1 } }

    private func refreshCatalog() {
        let normalized = PhotoContent.normalized(query)
        let cutoff = calendar.date(byAdding: .day, value: -age.rawValue, to: calendar.startOfDay(for: scannedAt))
        let visible = assets.values.filter { item in
            if page == .videos {
                guard !unverifiedVideos.contains(item.id) else { return false }
                return duplicateVideos ? videoPositions[item.id] != nil : (item.byteCount ?? 0) >= videoMinimum
            }
            guard item.media == .photo else { return false }
            switch page {
            case .content: return content?.items[item.id]?.matches(normalized, category) == true
            case .filters: return filter.accepts(item, calendar: calendar)
            case .screenshots:
                guard item.details.isScreenshot else { return false }
                if age == .all { return true }
                if age == .undated { return item.photoDate == nil }
                guard let date = item.photoDate, let cutoff else { return false }
                return date < cutoff
            case .large: return (item.byteCount ?? 0) >= minimumBytes
            case .blurry: return blur?.suspected.contains(item.id) == true
            default: return false
            }
        }
        browseItems = visible.sorted {
            if page == .videos, duplicateVideos, let a = videoPositions[$0.id], let b = videoPositions[$1.id], a != b {
                return a < b
            }
            if page == .large || page == .videos, $0.byteCount != $1.byteCount { return ($0.byteCount ?? 0) > ($1.byteCount ?? 0) }
            if $0.photoDate != $1.photoDate { return ($0.photoDate ?? .distantPast) > ($1.photoDate ?? .distantPast) }
            return $0.id.fields.lexicographicallyPrecedes($1.id.fields)
        }
        browseBytes = visible.reduce(Int64(0)) { photoTotal($0, $1.byteCount ?? 0) }
        focus = browseItems.first?.id
    }

    package func setLevel(_ newValue: SimilarityLevel) {
        guard page == .similar, !busy, layer == .grid, newValue != level else { return }
        level = newValue
        rebuildGroups()
    }

    package func toggleSuggestions() { suggestions.toggle() }

    package func ignore(_ group: PhotoGroup) async {
        guard page == .similar, !busy, layer == .grid, let match = match(group) else { return }
        let token = session
        do {
            try await coordinator?.ignore(match.signature)
            guard session == token, !busy, page == .similar, layer == .grid else { return }
            visual?.ignored.insert(match.signature)
            rebuildGroups()
        } catch { if session == token { notice = .cache } }
    }

    package func restoreIgnored() async {
        guard page == .similar, !busy, layer == .grid else { return }
        let token = session
        do {
            try await coordinator?.restoreIgnored()
            guard session == token, !busy, page == .similar, layer == .grid else { return }
            visual?.ignored.removeAll()
            rebuildGroups()
        } catch { if session == token { notice = .cache } }
    }

    package func cancel() {
        if phase == .validating, submission?.cancel() == true {
            cleanup?.cancel()
            phase = .stopping
            return
        }
        guard phase == .scanning else { return }
        phase = .stopping
        run?.result.cancel()
    }

    package func close() {
        _ = submission?.cancel()
        cleanup?.cancel()
        cleanup = nil
        report = nil
        historyRequest = UUID()
        confirmClearHistory = false
        confirmClearCache = false
        history = []
        historyFailed = false
        access = [:]
        cacheBytes = nil
        run?.result.cancel()
        run = nil
        resetResults()
        providers = []
        sources = []
        page = .overview
    }

    package func imageTicket(for id: PhotoAsset.ID) -> ImageTicket { ImageTicket(session: session, id: id) }

    package func acceptsPreview(_ ticket: ImageTicket) -> Bool {
        session == ticket.session && layer == .preview && focus == ticket.id && !unavailable.contains(ticket.id)
    }

    package func loadImage(_ item: PhotoAsset, size: Int) async throws -> CGImage {
        guard assets[item.id] == item, let source = providers.first(where: { item.sources.contains($0.id) }) else {
            throw PhotoReadError.unavailable
        }
        let token = session
        do {
            let image = try await source.thumbnail(for: item.id, maxPixelSize: size)
            try await validate(item, from: source)
            try Task.checkCancellation()
            guard token == session else { throw CancellationError() }
            return image
        } catch {
            guard !Task.isCancelled, session == token else { throw CancellationError() }
            if error as? PhotoReadError == .permissionDenied && !source.id.isFolder {
                await remove(source.id)
                notice = .denied
            } else {
                markUnavailable([item.id])
            }
            throw error
        }
    }

    package func navigate(_ page: Page) {
        guard !busy, layer == .grid else { return }
        confirmClearHistory = false
        confirmClearCache = false
        if (self.page == .videos) != (page == .videos) { resetResults() }
        if self.page == .settings || page == .settings || self.page == .history || page == .history || self.page.isCatalog || page.isCatalog || (self.page == .similar) != (page == .similar) {
            self.page = page
            rebuildGroups()
            return
        }
        if page != .duplicates && !policy.selected.isEmpty {
            discarded = policy.selected.count
            clearSelection()
        }
        self.page = page
        focus = groups.first?.members.first?.id
    }

    package func openPreview(_ id: PhotoAsset.ID) {
        guard assets[id] != nil, layer == .grid || layer == .compare else { return }
        previewOrigin = layer
        focus = id
        layer = .preview
    }

    package func compare(_ id: PhotoAsset.ID) {
        guard reviewingGroups, let index = positions[id] else { return }
        let group = groups[index]
        returnFocus = id
        let keeper = keeper(group)?.id
        focus = id == keeper ? group.members.first { $0.id != keeper }?.id : id
        layer = .compare
    }

    package func movePhoto(_ delta: Int) {
        if page.isCatalog {
            guard let index = browseItems.firstIndex(where: { $0.id == focus }) else { return }
            let n = browseItems.count
            focus = browseItems[(index + delta % n + n) % n].id
            return
        }
        guard reviewingGroups, let group = currentGroup else { return }
        let comparing = layer == .compare || (layer == .preview && previewOrigin == .compare)
        let items = group.members.filter { !comparing || $0.id != keeper(group)?.id }
        guard let index = items.firstIndex(where: { $0.id == focus }) else { return }
        focus = items[(index + delta + items.count) % items.count].id
    }

    package func moveGroup(_ delta: Int) {
        guard layer == .grid, let focus, let index = positions[focus], groups.indices.contains(index + delta) else { return }
        self.focus = groups[index + delta].members.first?.id
    }

    package func candidate(_ id: PhotoAsset.ID) {
        guard layer == .compare, let group = currentGroup, group.members.contains(where: { $0.id == id }),
              keeper(group)?.id != id else { return }
        focus = id
    }

    package func keep(_ id: PhotoAsset.ID) {
        guard reviewingGroups, !busy, policy.mayKeep(id) else { return }
        let old = policy.keeper(for: id)
        policy.keep(id)
        if page == .similar, let index = positions[id] { manualKeep[groups[index].id] = id }
        if layer == .compare || (layer == .preview && previewOrigin == .compare) {
            if focus == id && old != id { focus = old }
        } else { focus = id }
        updateReview()
    }

    package func smartSelect() {
        guard page == .duplicates, layer == .grid, phase == .finished else { return }
        policy.smartSelect(visible: Set(positions.keys))
        discarded = 0
        updateReview()
    }

    package func clearSelection() {
        policy.clear()
        updateReview()
    }

    package func toggle(_ id: PhotoAsset.ID) {
        guard reviewingGroups, !busy, policy.maySelect(id) else { return }
        policy.toggle(id)
        focus = id
        discarded = 0
        updateReview()
    }

    private func updateReview() {
        pending = nil
        if case .confirmation = layer { layer = .review }
        let byScope = Dictionary(grouping: policy.selected.compactMap { assets[$0] }, by: { $0.id.scope })
        sections = byScope.map { scope, items in
            Section(scope: scope, targets: items.sorted { $0.id.fields.lexicographicallyPrecedes($1.id.fields) })
        }.sorted { $0.targets[0].id.fields.lexicographicallyPrecedes($1.targets[0].id.fields) }
        if layer == .review && sections.isEmpty { layer = .grid }
    }

    package func review() {
        guard !busy, !sections.isEmpty, layer == .grid else { return }
        layer = .review
    }

    package func confirm(_ scope: PhotoRemovalScope) {
        guard layer == .review, let plan = makePlan(scope) else { return }
        pending = plan
        layer = .confirmation(scope)
    }

    private func makePlan(_ scope: PhotoRemovalScope) -> PhotoCleanupPlan? {
        guard phase == .finished, reviewingGroups,
              let section = sections.first(where: { $0.scope == scope }) else { return nil }
        var entries: [PhotoCleanupPlan.Entry] = []
        for item in section.targets {
            guard policy.selected.contains(item.id), policy.maySelect(item.id),
                  let id = policy.keeper(for: item.id), let keeper = assets[id], policy.mayKeep(id),
                  !policy.selected.contains(id), let group = positions[id], positions[item.id] == group else { return nil }
            if page == .similar {
                guard groups[group].kind == .similar, match(groups[group]) != nil,
                      let targetHash = visual?.evidence[item.id], let keeperHash = visual?.evidence[id] else { return nil }
                entries.append(.init(target: item, keeper: keeper, digest: targetHash, similarKeeperDigest: keeperHash))
            } else {
                guard groups[group].kind == .exact, case let .verified(digest, _) = analyses[item.id],
                      analyses[id] == analyses[item.id] else { return nil }
                entries.append(.init(target: item, keeper: keeper, digest: digest))
            }
        }
        return PhotoCleanupPlan(scanID: session, entries: entries)
    }

    package func approve(_ id: UUID) async {
        guard !Task.isCancelled, let writes, let plan = pending, plan.id == id, plan.scanID == session,
              layer == .confirmation(plan.scope), makePlan(plan.scope)?.entries == plan.entries else { return }
        // Consume synchronously before the first suspension, including a second click in the same event loop.
        pending = nil
        layer = .grid
        phase = .validating
        let gate = PhotoSubmissionGate()
        submission = gate
        let service = ApprovedPhotoRemoval(approved: plan, providers: providers, adapters: writes) { [weak self] in
            guard gate.begin() else { return false }
            Task { @MainActor in
                if self?.session == plan.scanID, self?.phase == .validating { self?.phase = .removing }
            }
            return true
        }
        let task = Task { try? await service.remove(plan) }
        cleanup = task
        let result = await task.value
        if let result {
            let entry = PhotoHistoryEntry(result)
            if let store = coordinator?.historyStore {
                do { try await store.recordHistory(entry) }
                catch { historyFailed = true }
            } else if persistent { historyFailed = true }
            else if session == plan.scanID { history = Array(([entry] + history).prefix(30)) }
        }
        guard session == plan.scanID else { return }
        cleanup = nil
        submission = nil
        report = result
        clearSelection()
        phase = .ready
        await scan()
    }

    package func loadHistory() async {
        guard page == .history else { return }
        let request = UUID()
        historyRequest = request
        if coordinator == nil, persistent {
            let created = await Task.detached { PhotoScanCoordinator.indexed() }.value
            guard request == historyRequest else { return }
            if coordinator == nil { coordinator = created }
        }
        guard let store = coordinator?.historyStore else { historyFailed = persistent; return }
        do {
            let records = try await store.history()
            guard request == historyRequest else { return }
            history = records
        } catch { historyFailed = true }
    }

    package func clearHistory() async {
        guard page == .history, !busy else { return }
        historyRequest = UUID()
        do {
            if let store = coordinator?.historyStore { try await store.clearHistory() }
            else if persistent { historyFailed = true; return }
            history = []
            historyFailed = false
        } catch { historyFailed = true }
    }

    package func dismissReport() { report = nil }

    package func back() {
        pending = nil
        switch layer {
        case .preview: layer = previewOrigin
        case .compare: focus = returnFocus; layer = .grid
        case .confirmation: layer = .review
        case .review: layer = .grid
        case .grid: break
        }
    }
}

extension PhotoCleanerModel {
    /// A Shelf drop is an explicit request for these folders only. Never replace a pending review.
    package func scanDropped(_ urls: [URL]) async {
        guard !busy, layer == .grid, policy.selected.isEmpty, !urls.isEmpty else { return }
        let token = session
        let previous = phase
        phase = .authorizing
        let accepted = await Task.detached { [whitelist] in
            urls.compactMap { url in (try? FolderPhotoSource(root: url, whitelist: whitelist)).map { ($0, url) } }
        }.value
        guard token == session else { return }
        phase = previous
        guard !accepted.isEmpty else { notice = refused(.inaccessible); return }
        var folders: [PhotoSourceID: URL] = [:]
        var selected: [any PhotoSource] = []
        for (provider, url) in accepted where folders[provider.id] == nil {
            selected.append(provider)
            folders[provider.id] = url
        }
        replaceSources(selected, folders: folders)
        report = nil
        page = .duplicates
        await scan()
        if accepted.count != urls.count, !sources.isEmpty { notice = refused(.inaccessible) }
    }

    package func configureSchedule(_ frequency: PhotoFrequency, now: Date = Date()) async {
        guard !busy, layer == .grid else { return }
        if frequency == .off {
            automation.configure(.off, roots: [], now: now)
            return
        }
        guard !sources.isEmpty else { return }
        let previous = phase, token = session
        phase = .authorizing
        notice = nil
        defer { if token == session { phase = previous } }
        for provider in providers {
            let status = await provider.authorization()
            guard session == token else { return }
            guard status == .authorized else { notice = provider.id.isFolder ? refused(.inaccessible) : .denied; return }
        }
        let selection = sources, persist = automation.persistent
        do {
            let roots = try await Task.detached { try PhotoAutomation.capture(selection, persist: persist) }.value
            guard token == session else { return }
            automation.configure(frequency, roots: roots, now: now)
        } catch { if token == session { notice = .inaccessible } }
    }

    /// Resolve only the previously opted-in sources, without mounting volumes or requesting permissions.
    package func restoreSchedule() async {
        guard !busy, sources.isEmpty, automation.frequency != .off, automation.persistent else { return }
        let token = session, roots = automation.roots
        phase = .authorizing
        let resolved = await Task.detached { [whitelist] in
            roots.compactMap { try? PhotoAutomation.resolve($0, whitelist: whitelist) }
        }.value
        guard token == session else { return }
        phase = .ready
        guard resolved.count == roots.count else { notice = refused(.inaccessible); return }
        providers = resolved.map(\.0)
        sources = resolved.map { Source(id: $0.0.id, folder: $0.1) }
        await refreshAccess()
    }

    /// The controller invokes this on its timer. There is no submission or permission request in this path.
    @discardableResult
    package func runScheduled(at now: Date = Date()) async -> Int {
        guard let due = automation.next, now >= due, !busy, layer == .grid, policy.selected.isEmpty,
              page == .overview || page == .duplicates, report == nil, !Task.isCancelled else { return 0 }
        if sources.isEmpty { await restoreSchedule() }
        guard canScan, automation.next == due, sources.count == automation.roots.count,
              providers.allSatisfy({ automation.includes($0.id) }) else { return 0 }
        let token = session, previous = phase
        phase = .authorizing
        for source in providers {
            let status = await source.authorization()
            guard token == session else { return 0 }
            if status != .authorized {
                phase = previous
                if source.id.isFolder, status == .restricted {
                    notice = refused(.inaccessible)
                } else if case .limited = status {
                    await refreshAccess()
                    notice = .limited
                } else {
                    await remove(source.id)
                    notice = source.id.isFolder ? .inaccessible : .denied
                }
                return 0
            }
        }
        phase = previous
        guard !Task.isCancelled else { return 0 }
        automation.advance(now)
        await scan()
        guard phase == .finished, summary.errors == 0, summary.unverified == 0,
              notice == nil || notice == .cache, !Task.isCancelled else { return 0 }
        return automation.observe(exactGroups, analyses: analyses)
    }

    package func openScheduledResults() {
        guard !busy, layer == .grid, policy.selected.isEmpty else { return }
        navigate(.duplicates)
    }

    package func refreshSettings() async {
        guard !busy else { return }
        let token = session
        var states: [PhotoSourceID: PhotoAccessStatus] = [:]
        for source in providers {
            switch await source.authorization() {
            case .authorized: states[source.id] = .authorized
            case .limited: states[source.id] = .limited
            case .restricted where source.id.isFolder: states[source.id] = .unavailable
            case .denied, .restricted: states[source.id] = .denied
            default: states[source.id] = .unavailable
            }
        }
        guard session == token, !busy else { return }
        access = states
        await prepareCoordinator()
        let bytes = try? await coordinator?.storageBytes()
        if session == token, !busy { cacheBytes = bytes }
    }

    package func clearAnalysisCache() async {
        guard page == .settings, !busy, layer == .grid else { return }
        resetResults()
        let token = session
        phase = .authorizing
        await prepareCoordinator()
        guard token == session else { return }
        let bytes = try? await coordinator?.storageBytes(clear: true)
        guard token == session else { return }
        cacheBytes = bytes
        if bytes == nil { notice = .cache }
        phase = .ready
    }
}
