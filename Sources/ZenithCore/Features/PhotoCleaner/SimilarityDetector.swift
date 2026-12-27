import Accelerate
import CoreGraphics
import Foundation

package enum SimilarityLevel: CaseIterable, Sendable {
    case strict, balanced, wide

    // Provisional L2 cutoffs for feature print revision 2. Do not reuse for other revisions.
    var cutoff: Float {
        switch self { case .strict: 0.24; case .balanced: 0.38; case .wide: 0.54 }
    }
}

struct VisualSample: Sendable {
    let item: PhotoAsset
    let digest: Data
    let features: PhotoFeatures
}

package struct PhotoMatch: Sendable {
    package enum Sequence: Sendable { case burst, estimated }
    let group: PhotoGroup
    let signature: Data
    package let sequence: Sequence?
    package let best: PhotoAsset.ID?
    package let reasons: [PhotoSignal]
    package let warnings: [PhotoAsset.ID: [PhotoSignal]]
}

struct VisualReport: Sendable {
    var matches: [SimilarityLevel: [PhotoMatch]] = [:]
    var evidence: [PhotoAsset.ID: Data] = [:]
    var ignored = Set<Data>()
    var skipped = 0
}

struct SimilarityDetector: Sendable {
    typealias Extract = @Sendable (PhotoAsset, CGImage) throws -> PhotoFeatures
    let extract: Extract
    init(extract: @escaping Extract = PhotoFeatures.extract) { self.extract = extract }

    static let version = 3
    static func signature(_ group: PhotoGroup, revision: Int) -> Data {
        photoKey(["visual-v2", String(revision), group.id.base64EncodedString()])
    }

    static func matches(_ input: [VisualSample], level: SimilarityLevel) -> [PhotoMatch] {
        grouped(input, levels: [level])[level] ?? []
    }

    private static func grouped(_ input: [VisualSample], levels: [SimilarityLevel]) -> [SimilarityLevel: [PhotoMatch]] {
        let byRoot = Dictionary(grouping: input) { $0.item.sources.min { $0.fields.lexicographicallyPrecedes($1.fields) } }
        var combined: [SimilarityLevel: [PhotoMatch]] = [:]
        for source in byRoot.keys.compactMap({ $0 }).sorted(by: { $0.fields.lexicographicallyPrecedes($1.fields) }) {
            guard !Task.isCancelled, let values = byRoot[source] else { break }
            for (level, matches) in groupRoot(values, levels: levels) {
                combined[level, default: []].append(contentsOf: matches)
            }
        }
        return combined
    }

    private static func groupRoot(_ input: [VisualSample], levels: [SimilarityLevel]) -> [SimilarityLevel: [PhotoMatch]] {
        let ordered = input.sorted { $0.item.id.fields.lexicographicallyPrecedes($1.item.id.fields) }
        var used = Set<PhotoAsset.ID>()
        var originals = Set<Data>()
        let samples = ordered.filter {
            $0.features.revision == 2 && !$0.features.vector.isEmpty && $0.features.vector.allSatisfy(\.isFinite)
                && $0.digest.count == 32 && used.insert($0.item.id).inserted && originals.insert($0.digest).inserted
        }
        var output: [SimilarityLevel: [PhotoMatch]] = [:]
        var assigned: [SimilarityLevel: Set<Int>] = [:]
        let candidates = VisualCandidates(samples)
        for (i, anchor) in samples.enumerated() {
            if Task.isCancelled { return [:] }
            let active = levels.filter { assigned[$0]?.contains(i) != true }
            guard !active.isEmpty else { continue }
            let neighbors: [(Int, Float)] = candidates.neighbors(i).compactMap { j in
                let a = anchor.features.vector, b = samples[j].features.vector
                guard a.count == b.count else { return nil }
                let distance = sqrt(vDSP.distanceSquared(a, b))
                return distance <= SimilarityLevel.wide.cutoff ? (j, distance) : nil
            }
            for level in active {
                var members = [i]
                for (j, distance) in neighbors where distance <= level.cutoff && assigned[level]?.contains(j) != true {
                    members.append(j)
                }
                guard members.count > 1, let match = makeMatch(members.map { samples[$0] }) else { continue }
                assigned[level, default: []].formUnion(members)
                output[level, default: []].append(match)
            }
        }
        return output
    }

    private static func makeMatch(_ samples: [VisualSample]) -> PhotoMatch? {
        let items = samples.map(\.item)
        guard let first = items.first else { return nil }
        let quality = Dictionary(uniqueKeysWithValues: samples.map { ($0.item.id, $0.features.quality) })
        let best = PhotoQuality.best(items, scores: quality)
        let keeper = items.first { $0.id == best && $0.canWitness } ?? items.min(by: PhotoAsset.keeperFirst) ?? first
        guard let group = PhotoGroup(members: items, keeper: keeper.id, kind: .similar) else { return nil }
        var sequence: PhotoMatch.Sequence?
        if let id = first.details.burstID, !id.isEmpty, items.allSatisfy({ $0.details.burstID == id }) {
            sequence = .burst
        } else if let time = first.captureTime, items.allSatisfy({
            $0.details.burstID == nil && abs($0.captureTime?.timeIntervalSince(time) ?? .infinity) <= 5
        }) { sequence = .estimated }
        let reasons = best.flatMap { id in quality[id]?.advantages(over: quality.filter { $0.key != id }.map(\.value)) }
        return PhotoMatch(group: group, signature: signature(group, revision: version), sequence: sequence,
                          best: best, reasons: reasons ?? [], warnings: quality.mapValues(\.warnings))
    }
}

/// Requires samples in stable ID order. Nine disjoint bands ensure that eight
/// changed bits leave a common bucket before the window and ranking caps.
struct VisualCandidates {
    private static func key(_ hash: UInt64, band: Int) -> UInt8 {
        // Eight 7-bit bands followed by the upper byte.
        UInt8(truncatingIfNeeded: hash >> (7 * band)) & (band == 8 ? 255 : 127)
    }

    let samples: [VisualSample]
    private var bands: [[UInt8: [Int]]] = []
    private var bursts: [String: [Int]] = [:]
    private var timeline: [Int] = []

    init(_ samples: [VisualSample]) {
        self.samples = samples
        for i in samples.indices {
            if let id = samples[i].item.details.burstID, !id.isEmpty { bursts[id, default: []].append(i) }
            if samples[i].item.captureTime != nil { timeline.append(i) }
        }
        timeline.sort {
            (samples[$0].item.captureTime ?? .distantPast, $0) < (samples[$1].item.captureTime ?? .distantPast, $1)
        }
        let byHash = samples.indices.sorted { samples[$0].features.hash < samples[$1].features.hash }
        for band in 0..<9 {
            if Task.isCancelled { break }
            bands.append(Dictionary(grouping: byHash) { Self.key(samples[$0].features.hash, band: band) })
        }
    }

    private func window(_ ids: [Int], precedes: (Int) -> Bool) -> ArraySlice<Int> {
        guard ids.count > 64 else { return ids[...] }
        var lo = 0, hi = ids.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if precedes(ids[mid]) { lo = mid + 1 } else { hi = mid }
        }
        let start = min(max(0,lo-32), ids.count-64)
        return ids[start..<(start+64)]
    }

    func neighbors(_ i: Int) -> [Int] {
        let a = samples[i], h = a.features.hash, burst = a.item.details.burstID
        var ids = Set<Int>()
        if let burst, let bucket = bursts[burst] { ids.formUnion(window(bucket) { $0 < i }) }
        if let t = a.item.captureTime {
            for j in window(timeline, precedes: { (samples[$0].item.captureTime ?? .distantPast, $0) < (t, i) })
                where abs(samples[j].item.captureTime?.timeIntervalSince(t) ?? .infinity) <= 5 { ids.insert(j) }
        }
        for (n, band) in bands.enumerated() {
            let key = Self.key(h, band: n)
            if let bucket = band[key] {
                ids.formUnion(window(bucket) { (samples[$0].features.hash,$0) < (h,i) })
            }
        }
        func rank(_ j: Int) -> (Int, Int, Double, Int) {
            let b = samples[j]
            let dt = a.item.captureTime.flatMap { t in b.item.captureTime.map { abs(t.timeIntervalSince($0)) } }
            return (burst != nil && burst == b.item.details.burstID ? 0 : 1,
                    (h ^ b.features.hash).nonzeroBitCount, dt ?? .infinity, j)
        }
        let valid = ids.filter { $0 > i && !samples[$0].item.sources.isDisjoint(with: a.item.sources) }
        return Array(valid.sorted { rank($0) < rank($1) }.prefix(64))
    }
}

extension SimilarityDetector {
    func analyze(_ input: PhotoScanResult, sources: [PhotoSourceID: any PhotoSource], index: (any PhotoIndexStore)?,
                 reviews: (any PhotoReviewStore)?, progress: @Sendable (Int, Int) -> Void) async -> PhotoScanResult {
        var result = input
        var report = VisualReport()
        var samples: [VisualSample] = []
        let detector = DuplicateDetector()
        let cache = index as? any PhotoVisualIndex
        var last = ContinuousClock.now
        progress(0, input.assets.count)
        // One thumbnail and one Vision request at a time, never retaining an image in the report.
        for (position, item) in input.assets.enumerated() {
            if Task.isCancelled { return input }
            if last.duration(to: .now) >= .milliseconds(100) {
                progress(position, input.assets.count)
                last = .now
            }
            guard item.media == .photo, item.revision != nil, !input.unverified.contains(item.id),
                  let id = item.sources.min(by: { $0.fields.lexicographicallyPrecedes($1.fields) }),
                  let source = sources[id], input.failures[id] == nil else { report.skipped += 1; continue }
            do {
                let digest = try await detector.freshDigest(item, source: source)
                var features: PhotoFeatures?
                let store = input.limited.contains(id) ? nil : cache
                do { features = try await store?.features(item, source: id, digest: digest) }
                catch { result.duplicates.cacheFailed = true }
                if features == nil {
                    let image = try await source.thumbnail(for: item.id, maxPixelSize: 512)
                    try Task.checkCancellation()
                    let value = try extract(item, image)
                    let live = try await source.metadata(for: item.id)
                    guard live.id == item.id, live.revision == item.revision,
                          live.protections.isSubset(of: item.protections) else { throw PhotoReadError.unavailable }
                    features = value
                    do { try await store?.saveFeatures(.init(item: item, digest: digest, features: value), source: id) }
                    catch { result.duplicates.cacheFailed = true }
                }
                guard let features else { throw PhotoReadError.unavailable }
                samples.append(.init(item: item, digest: digest, features: features))
                report.evidence[item.id] = digest
            } catch { report.skipped += 1 }
        }
        progress(input.assets.count, input.assets.count)
        report.matches = Self.grouped(samples, levels: SimilarityLevel.allCases)
        if let reviews {
            let signatures = Set(report.matches.values.flatMap { $0.map(\.signature) })
            for signature in signatures {
                if Task.isCancelled { return input }
                do { if try await reviews.isIgnored(signature) { report.ignored.insert(signature) } }
                catch { result.duplicates.cacheFailed = true; break }
            }
        }
        result.visual = report
        return await result.checkingLibraryAccess(sources, index: index)
    }
}

extension PhotoScanResult {
    func checkingLibraryAccess(_ sources: [PhotoSourceID: any PhotoSource], index: (any PhotoIndexStore)?) async -> Self {
        for (id, source) in sources where !id.isFolder && failures[id] == nil {
            switch await source.authorization() {
            case .authorized: continue
            case let .limited(ids) where limited.contains(id) &&
                !assets.contains(where: { $0.sources.contains(id) && !ids.contains($0.id) }): continue
            default:
                try? await index?.invalidate(id)
                return PhotoScanResult(phase: .failed, failures: [id: .permissionDenied])
            }
        }
        return self
    }
}
