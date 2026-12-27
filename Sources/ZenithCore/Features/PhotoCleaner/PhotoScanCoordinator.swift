import Foundation
import ZenithFoundation

enum PhotoScanError: Error { case busy, noSources }

struct PhotoScanSummary: Encodable, Sendable {
    var processed = 0
    var errors = 0
    var skipped = 0
    var unverified = 0
}

struct PhotoScanResult: Sendable {
    var phase: PhotoScanProgress.Phase = .completed
    var assets: [PhotoAsset] = []
    var unverified: Set<PhotoAsset.ID> = []
    var failures: [PhotoSourceID: PhotoReadError] = [:]
    var limited: Set<PhotoSourceID> = []
    var summary = PhotoScanSummary()
    /// Why originals could not be read, for the log. A photo only in iCloud is `notLocal`, which is not an error.
    var unread: [PhotoReadError: Int] = [:]
    /// Listed by a source, then not found when asked about one by one. For the log too.
    var notFoundAgain = 0
    var duplicates = PhotoDuplicateReport()
    var visual: VisualReport?
    var content: PhotoContentReport?
    var blur: PhotoBlurReport?
    var scannedAt = Date()
}

struct PhotoScanRun: Sendable {
    let id: UUID
    let progress: AsyncStream<PhotoScanProgress>
    let result: Task<PhotoScanResult, Never>
}

/// One scan at a time. Comparison pulls at most two originals at a time.
/// Only the summary is suitable for diagnostics. Source IDs and assets stay in the session.
actor PhotoScanCoordinator {
    private var current: PhotoScanRun?

    private let index: (any PhotoIndexStore)?
    private let detector: DuplicateDetector
    private let cacheFailed: Bool
    private let clock: (any PhotoClock)?
    private let contentAnalyzer: PhotoContentAnalyzer
    nonisolated let historyStore: (any PhotoHistoryStore)?
    private let similarity: SimilarityDetector
    private let reviews: (any PhotoReviewStore)?

    init(index: (any PhotoIndexStore)? = nil, detector: DuplicateDetector = .init(), cacheFailed: Bool = false,
         similarity: SimilarityDetector = .init(), reviews: (any PhotoReviewStore)? = nil, clock: (any PhotoClock)? = nil,
         contentAnalyzer: PhotoContentAnalyzer = .init()) {
        self.contentAnalyzer = contentAnalyzer
        self.historyStore = reviews as? any PhotoHistoryStore
        self.clock = clock
        self.similarity = similarity
        self.reviews = reviews
        self.index = index
        self.detector = detector
        self.cacheFailed = cacheFailed
    }

    static func indexed(directory: URL = URL.cachesDirectory.appending(path: "Zenith/CleanPhotos")) -> PhotoScanCoordinator {
        let preferences = URL.applicationSupportDirectory.appending(path: "Zenith/CleanPhotos/Reviews")
        let user = directory == URL.cachesDirectory.appending(path: "Zenith/CleanPhotos")
        let reviews = try? SQLitePhotoIndex(directory: user ? preferences : directory.appending(path: "Reviews"))
        let index = try? SQLitePhotoIndex(directory: directory)
        return PhotoScanCoordinator(index: index, cacheFailed: index == nil || reviews == nil, reviews: reviews)
    }

    func ignore(_ signature: Data) async throws {
        try await reviews?.ignore(signature)
    }

    func restoreIgnored() async throws {
        try await reviews?.restoreIgnored()
    }

    func start(sources: [any PhotoSource], similar: Bool = false, blur: Bool = false,
               content: Bool = false, videos: Bool = false) throws -> PhotoScanRun {
        guard current == nil else { throw PhotoScanError.busy }
        guard !sources.isEmpty else { throw PhotoScanError.noSources }
        let id = UUID()
        let (progress, continuation) = AsyncStream<PhotoScanProgress>.makeStream(bufferingPolicy: .bufferingNewest(2))
        let task = Task {
            let result = await scan(id, sources: sources, similar: similar, blur: blur, content: content, videos: videos, progress: continuation)
            current = nil
            continuation.finish()
            return result
        }
        let run = PhotoScanRun(id: id, progress: progress, result: task)
        current = run
        return run
    }

    @discardableResult
    func forget(_ id: PhotoSourceID) async -> Bool {
        do {
            try await index?.invalidate(id)
            return index != nil || !cacheFailed
        } catch { return false }
    }

    func storageBytes(clear: Bool = false) async throws -> Int64 {
        guard current == nil else { throw PhotoScanError.busy }
        guard let index else {
            if cacheFailed { throw PhotoReadError.unavailable }
            return 0
        }
        if clear { try await index.clear() }
        return try await index.storageBytes()
    }

    func cancel(_ id: UUID) {
        guard current?.id == id else { return }
        current?.result.cancel()
    }

    private func scan(_ id: UUID, sources: [any PhotoSource], similar: Bool, blur: Bool, content: Bool, videos: Bool,
                      progress: AsyncStream<PhotoScanProgress>.Continuation) async -> PhotoScanResult {
        var result = PhotoScanResult()
        if let clock { result.scannedAt = await clock.now() }
        result.duplicates.cacheFailed = cacheFailed
        var providers: [PhotoSourceID: any PhotoSource] = [:]
        var incomplete = Set<PhotoSourceID>()
        var positions: [PhotoAsset.ID: Int] = [:]
        var active: PhotoSourceID?
        var last = ContinuousClock.now
        func publish(_ phase: PhotoScanProgress.Phase, final: Bool = false) {
            let counts = result.summary
            progress.yield(.init(scanID: id, source: active, phase: phase, processed: counts.processed,
                                 total: final ? counts.processed : nil, skipped: counts.skipped, errors: counts.errors))
            last = .now
        }
        publish(.listing)
        for source in sources where providers[source.id] == nil {
            if Task.isCancelled { break }
            let sourceID = source.id
            active = sourceID
            providers[sourceID] = source
            let access = await source.authorization()
            if case .limited = access { result.limited.insert(sourceID) }
            do {
                let stream = videos ? await source.videoAssets() : await source.assets()
                for try await item in stream {
                    try Task.checkCancellation()
                    guard item.media == (videos ? .video : .photo),
                          !videos || !item.protections.contains(.livePhoto) else { continue }
                    guard item.sources.contains(sourceID), item.id.belongs(to: sourceID) else {
                        throw PhotoReadError.invalidData
                    }
                    if let position = positions[item.id] {
                        if let merged = result.assets[position].mergingSources(of: item) {
                            result.assets[position] = merged
                        } else {
                            result.unverified.insert(item.id)
                            result.summary.errors += 1
                        }
                        continue
                    }
                    positions[item.id] = result.assets.count
                    result.assets.append(item)
                    result.summary.processed += 1
                    if last.duration(to: .now) >= .milliseconds(100) {
                        publish(.listing)
                    }
                }
            } catch {
                if Task.isCancelled { break }
                let reason = PhotoReadError.sanitized(error)
                result.failures[sourceID] = reason
                result.summary.errors += 1
                if case .library = sourceID, reason == .permissionDenied || reason == .disconnected {
                    // A library never shares a physical ID with another source. Discard its entire session.
                    result.limited.remove(sourceID)
                    result.assets.removeAll { $0.sources.contains(sourceID) }
                    result.unverified = result.unverified.filter { !$0.belongs(to: sourceID) }
                    positions = Dictionary(uniqueKeysWithValues: result.assets.enumerated().map { ($1.id, $0) })
                } else {
                    for item in result.assets where item.sources.contains(sourceID) { result.unverified.insert(item.id) }
                }
            }
            let issues = await source.scanIssues()
            if issues.errors > 0 || issues.unverified > 0 { incomplete.insert(sourceID) }
            result.summary.skipped += issues.skipped
            result.summary.errors += issues.errors
            result.notFoundAgain += issues.errors
            result.summary.unverified += issues.unverified
        }
        if !Task.isCancelled {
            active = nil
            publish(.analyzing)
            result = await detector.analyze(result, sources: providers, index: videos ? nil : index,
                                            incomplete: incomplete, media: videos ? .video : .photo)
        }
        if !videos && similar && !Task.isCancelled {
            result = await similarity.analyze(result, sources: providers, index: index, reviews: reviews) { done, total in
                progress.yield(.init(scanID: id, phase: .analyzing, processed: done, total: total, skipped: 0, errors: 0))
            }
        }
        if !videos && blur && !Task.isCancelled && result.phase != .failed {
            result = await PhotoBlurDetector().analyze(result, sources: providers, index: index) { done, total in
                progress.yield(.init(scanID: id, phase: .analyzing, processed: done, total: total, skipped: 0, errors: 0))
            }
        }
        if !videos && content && !Task.isCancelled && result.phase != .failed {
            result = await contentAnalyzer.analyze(result, sources: providers, index: index) { done, total in
                progress.yield(.init(scanID: id, phase: .analyzing, processed: done, total: total, skipped: 0, errors: 0))
            }
        }
        if Task.isCancelled {
            result = PhotoScanResult(phase: .cancelled, summary: result.summary)
        } else {
            result.summary.unverified += result.unverified.count
            if result.failures.count == providers.count { result.phase = .failed }
            log(result)
        }
        publish(result.phase, final: true)
        return result
    }

    /// Counts and reasons only: no name, path, Photos ID or digest may reach the log.
    private func log(_ result: PhotoScanResult) {
        let counts = result.summary
        guard counts.errors > 0 || counts.unverified > 0 else { return }
        let reasons = result.unread.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", ")
        ZenithLog.logger(.photoCleaner).notice("""
            Scan read \(counts.processed, privacy: .public) items: \(counts.errors, privacy: .public) errors, \
            \(counts.unverified, privacy: .public) unverified. Listed but not found again: \
            \(result.notFoundAgain, privacy: .public). Originals not read: \(reasons, privacy: .public)
            """)
    }
}
