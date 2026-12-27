import Observation
import CoreGraphics
import Foundation

@MainActor
@Observable
package final class PhotoCleanerModel {

    package internal(set) var automation: PhotoAutomation
    package internal(set) var access: [PhotoSourceID: PhotoAccessStatus] = [:]
    package internal(set) var cacheBytes: Int64?
    package var confirmClearCache = false
    package var activity: PhotoActivity? { phase == .scanning ? PhotoActivity(progress) : nil }
    /// Called inside every assignment of `phase` or `progress`, for the window controller, which shows `activity`.
    @ObservationIgnored package var onActivityChange: ((PhotoActivity?) -> Void)?
    package internal(set) var page = Page.overview
    package internal(set) var layer = Layer.grid
    package internal(set) var phase = Phase.ready { didSet { onActivityChange?(activity) } }
    package internal(set) var notice: Notice?
    package private(set) var progress: PhotoScanProgress? { didSet { onActivityChange?(activity) } }
    package internal(set) var sources: [Source] = []
    package private(set) var groups: [PhotoGroup] = []
    package internal(set) var policy = PhotoSelectionPolicy(.init())
    package private(set) var summary = Summary()
    package internal(set) var focus: PhotoAsset.ID?
    package private(set) var comparison: PhotoSourceComparison?
    package internal(set) var sections: [Section] = []
    package private(set) var unavailable = Set<PhotoAsset.ID>()
    package internal(set) var discarded = 0
    package private(set) var session = UUID()

    package internal(set) var report: PhotoCleanupResult?
    var pending: PhotoCleanupPlan?
    package var approvalID: UUID? { pending?.id }
    package var canSubmit: Bool { writes != nil && pending != nil && !busy }
    package private(set) var level = SimilarityLevel.balanced
    package private(set) var suggestions = true
    package internal(set) var age = PhotoScreenshotAge.all
    package internal(set) var minimumBytes: Int64 = 10_000_000
    package internal(set) var browseItems: [PhotoAsset] = []
    package internal(set) var browseBytes: Int64 = 0
    package var hasBlurScan: Bool { blur != nil }
    package var blurFailures: Int { blur?.failures ?? 0 }
    package var blurUncertain: Int { blur?.uncertain ?? 0 }
    package internal(set) var query = ""
    package internal(set) var category = PhotoContentCategory.all
    package internal(set) var filter = PhotoCatalogFilter()
    package internal(set) var duplicateVideos = false
    package internal(set) var videoMinimum: Int64 = 100_000_000
    package var compareFromFiles = true
    package var confirmClearHistory = false
    package internal(set) var history: [PhotoHistoryEntry] = []
    package internal(set) var historyFailed = false
    package private(set) var formats: [String] = []
    package private(set) var videoGroups: [PhotoGroup] = []
    var unverifiedVideos = Set<PhotoAsset.ID>()
    var videoPositions: [PhotoAsset.ID: Int] = [:]
    var content: PhotoContentReport?
    package var hasContentScan: Bool { content != nil }
    package var contentFailures: Int { content?.failures ?? 0 }
    @ObservationIgnored var historyRequest = UUID()
    var blur: PhotoBlurReport?
    let calendar: Calendar
    package private(set) var scannedAt = Date()
    var visual: VisualReport?
    private var visibleMatches: [Data: PhotoMatch] = [:]
    @ObservationIgnored var manualKeep: [Data: PhotoAsset.ID] = [:]
    var exactGroups: [PhotoGroup] = []
    let whitelist: CleanerWhitelistService
    @ObservationIgnored private var exactPolicy = PhotoSelectionPolicy(.init())
    package var exactCount: Int { exactGroups.count }
    package var analyzedSimilar: Bool { visual != nil }
    package var skippedSimilar: Int { visual?.skipped ?? 0 }
    package var hasIgnored: Bool { visual?.ignored.isEmpty == false }
    package var reviewingGroups: Bool { page == .duplicates || page == .similar }
    package func match(_ group: PhotoGroup) -> PhotoMatch? { visibleMatches[group.id] }
    @ObservationIgnored var analyses: [PhotoAsset.ID: PhotoAnalysis] = [:]
    @ObservationIgnored var submission: PhotoSubmissionGate?
    @ObservationIgnored var cleanup: Task<PhotoCleanupResult?, Never>?
    let writes: PhotoWriteAdapters?
    @ObservationIgnored var providers: [any PhotoSource] = []
    var assets: [PhotoAsset.ID: PhotoAsset] = [:]
    var positions: [PhotoAsset.ID: Int] = [:]
    @ObservationIgnored var returnFocus: PhotoAsset.ID?
    @ObservationIgnored var previewOrigin = Layer.grid
    @ObservationIgnored private(set) var scanMetrics = PhotoDuplicateReport.Metrics()
    @ObservationIgnored var coordinator: PhotoScanCoordinator?
    @ObservationIgnored private var run: PhotoScanRun?
    let persistent: Bool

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

    func resetResults() {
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
    func refused(_ reason: Notice) -> Notice {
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

    func prepareCoordinator() async {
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

    func rebuildGroups() {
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
}
