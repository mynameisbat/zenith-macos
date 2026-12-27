import CryptoKit
import Foundation

struct DuplicateDetector: Sendable {
    private typealias Providers = [PhotoSourceID: any PhotoSource]

    private struct Bucket: Hashable {
        let digest: Data
        let size: Int64
    }

    private let algorithm: Int
    private let transform: @Sendable (Data) -> Data
    private let chunkSize = 1 << 20

    init(algorithm: Int = 1, transform: @escaping @Sendable (Data) -> Data = { $0 }) {
        self.algorithm = algorithm
        self.transform = transform
    }

    func analyze(_ listing: PhotoScanResult, sources: [PhotoSourceID: any PhotoSource],
                 index: (any PhotoIndexStore)?, incomplete: Set<PhotoSourceID>, media: PhotoAsset.Media = .photo) async -> PhotoScanResult {
        var result = listing
        var cache = index
        let all = Set(sources.keys)
        var partial = incomplete.union(result.limited).union(result.failures.keys)
        let revoked = result.limited.union(result.failures.compactMap { $1 == .permissionDenied ? $0 : nil })
        for source in revoked {
            do { try await index?.invalidate(source) }
            catch { result.duplicates.cacheFailed = true; cache = nil }
        }

        let buckets = await candidates(&result, sources: sources, cache: &cache, media: media)
        let classes = await verify(buckets, sources: sources, result: &result)
        await recheckAccess(sources, result: &result)
        if Task.isCancelled && result.failures.isEmpty { return result }
        var excluded = result.limited
        partial.formUnion(result.limited)
        partial.formUnion(result.failures.keys)
        for (id, reason) in result.failures {
            if reason == .permissionDenied { excluded.insert(id) }
            if !id.isFolder && (reason == .permissionDenied || reason == .disconnected) {
                result.limited.remove(id)
                result.assets.removeAll { $0.sources.contains(id) }
                result.unverified = result.unverified.filter { !$0.belongs(to: id) }
            } else {
                for item in result.assets where item.sources.contains(id) { result.unverified.insert(item.id) }
            }
        }
        var entries: [PhotoIndexEntry] = []
        var valid = Set<PhotoAsset.ID>()
        for item in result.assets {
            guard !result.unverified.contains(item.id) else {
                partial.formUnion(item.sources)
                continue
            }
            valid.insert(item.id)
            if cache != nil, item.canWitness, item.sources.isDisjoint(with: excluded) {
                // Size-filtered singletons are still present. Preserve a matching old analysis without inventing one.
                entries.append(PhotoIndexEntry(asset: item, analysis: result.duplicates.analyses[item.id] ?? .pending))
            }
        }
        result.duplicates.analyses = result.duplicates.analyses.filter { valid.contains($0.key) }
        result.duplicates.summarize(classes.map { $0.filter { valid.contains($0.id) } }, assets: result.assets,
                                    unverified: result.unverified, sources: all, incomplete: partial)
        do {
            for source in excluded.subtracting(revoked) { try await index?.invalidate(source) }
            try Task.checkCancellation()
            try await cache?.commit(entries, algorithm: algorithm, completed: all.subtracting(partial))
        } catch { result.duplicates.cacheFailed = true }
        return result
    }

    private func candidates(_ result: inout PhotoScanResult, sources: Providers,
                            cache: inout (any PhotoIndexStore)?, media: PhotoAsset.Media) async -> [Bucket: [PhotoAsset]] {
        // Measure unknown originals before size filtering. Photos must prove local availability even on a warm scan.
        var counts: [Int64: Int] = [:]
        var measure: [Int] = [], files: [Int] = []
        for (position, asset) in result.assets.enumerated() where !result.unverified.contains(asset.id) {
            guard asset.media == media, asset.byteCount != 0 else {
                result.unverified.insert(asset.id)
                continue
            }
            if asset.id.scope == .files, let size = asset.byteCount {
                counts[size, default: 0] += 1
                files.append(position)
            } else {
                measure.append(position)
            }
        }

        var buckets: [Bucket: [PhotoAsset]] = [:]
        for position in measure + files {
            if Task.isCancelled { break }
            var asset = result.assets[position]
            let needsMeasurement = asset.byteCount == nil || asset.id.scope != .files
            if !needsMeasurement, let size = asset.byteCount, counts[size] == 1 { continue }
            guard let source = provider(asset, sources), result.failures[source.id] == nil else { continue }
            do {
                try await validate(asset, source)
                var cached: PhotoAnalysis?
                if !needsMeasurement && asset.canWitness {
                    do { cached = try await cache?.lookup(asset, algorithm: algorithm) }
                    catch { result.duplicates.cacheFailed = true; cache = nil }
                }
                let key: Bucket
                if case let .verified(digest, size) = cached, digest.count == 32, size == asset.byteCount {
                    key = Bucket(digest: digest, size: size)
                    result.duplicates.metrics.cacheHits += 1
                } else {
                    key = try await hash(asset, source)
                    result.duplicates.metrics.hashed += 1
                }
                try await validate(asset, source)
                if needsMeasurement { counts[key.size, default: 0] += 1 }
                if asset.byteCount == nil, let measured = PhotoAsset(
                    id: asset.id, sources: asset.sources, revision: asset.revision, name: asset.name,
                    media: asset.media, createdAt: asset.createdAt, byteCount: key.size, protections: asset.protections, details: asset.details
                ) {
                    asset = measured
                    result.assets[position] = measured
                }
                result.duplicates.analyses[asset.id] = .verified(digest: key.digest, byteCount: key.size)
                buckets[key, default: []].append(asset)
            } catch {
                result.reject(asset, from: source.id, reason: PhotoReadError.sanitized(error))
            }
        }

        return buckets
    }

    private func verify(_ buckets: [Bucket: [PhotoAsset]], sources: Providers,
                        result: inout PhotoScanResult) async -> [[PhotoAsset]] {
        var classes: [[PhotoAsset]] = []
        for bucket in buckets.values where bucket.count > 1 {
            var partitions: [[PhotoAsset]] = []
            candidate: for item in bucket.sorted(by: { $0.id.fields.lexicographicallyPrecedes($1.id.fields) }) {
                if Task.isCancelled { return [] }
                guard let source = provider(item, sources), result.failures[source.id] == nil else { continue }
                var i = 0
                while i < partitions.count {
                    let representative = partitions[i][0]
                    guard let other = provider(representative, sources), result.failures[other.id] == nil else {
                        partitions[i].removeFirst()
                        if partitions[i].isEmpty { partitions.remove(at: i) }
                        continue
                    }
                    do {
                        result.duplicates.metrics.comparisons += 1
                        if try await equal(item, source, representative, other) {
                            partitions[i].append(item)
                            continue candidate
                        }
                        i += 1
                    } catch let failure as StreamFailure {
                        result.reject(failure.item, from: failure.source, reason: failure.reason)
                        guard failure.item.id != item.id, result.failures[source.id] == nil else { continue candidate }
                        // Keep prior verified peers. Retry this candidate against the next live representative.
                        partitions[i].removeFirst()
                        if partitions[i].isEmpty { partitions.remove(at: i) }
                    } catch { return [] } // Cancelled run, discarded by the coordinator.
                }
                partitions.append([item])
            }
            classes.append(contentsOf: partitions.filter { $0.count > 1 })
        }
        return classes
    }

    private func recheckAccess(_ sources: Providers, result: inout PhotoScanResult) async {
        for (id, source) in sources where !id.isFolder && result.failures[id] == nil {
            let state = await source.authorization()
            switch state {
            case .authorized: break
            case let .limited(allowed):
                if result.assets.contains(where: { $0.sources.contains(id) && !allowed.contains($0.id) }) {
                    result.failures[id] = .permissionDenied
                    result.summary.errors += 1
                } else { result.limited.insert(id) }
            default:
                result.failures[id] = .permissionDenied
                result.summary.errors += 1
            }
        }
    }

    private func provider(_ item: PhotoAsset, _ sources: Providers) -> (any PhotoSource)? {
        item.sources.compactMap { sources[$0] }.min { $0.id.fields.lexicographicallyPrecedes($1.id.fields) }
    }

    private func validate(_ item: PhotoAsset, _ source: any PhotoSource) async throws {
        try Task.checkCancellation()
        let live = try await source.metadata(for: item.id)
        guard live.id == item.id, live.revision == item.revision, live.media == item.media,
              live.byteCount == nil || item.byteCount == nil || live.byteCount == item.byteCount,
              live.protections.isSubset(of: item.protections) else { throw PhotoReadError.unavailable }
    }

    func freshDigest(_ item: PhotoAsset, source: any PhotoSource) async throws -> Data {
        try await validate(item, source)
        let value = try await hash(item, source)
        try await validate(item, source)
        return value.digest
    }

    /// The cleanup pass never reads the index or accepts a cached digest in place of the original.
    func verifyOriginals(_ entry: PhotoCleanupPlan.Entry, source: any PhotoSource) async throws {
        let target = try await hash(entry.target, source)
        let keeper = try await hash(entry.keeper, source)
        if let expected = entry.similarKeeperDigest {
            guard target.digest == entry.digest, keeper.digest == expected else { throw PhotoReadError.invalidData }
            return
        }
        guard target == keeper, target.digest == entry.digest,
              try await equal(entry.target, source, entry.keeper, source) else { throw PhotoReadError.invalidData }
    }

    private func hash(_ item: PhotoAsset, _ source: any PhotoSource) async throws -> Bucket {
        var count: Int64 = 0
        var sha = SHA256()
        for try await chunk in await source.original(for: item.id, chunkSize: chunkSize) {
            try Task.checkCancellation()
            guard Int64(chunk.count) <= (item.byteCount ?? Int64.max) - count else { throw PhotoReadError.invalidData }
            count += Int64(chunk.count)
            sha.update(data: chunk)
        }
        guard count > 0, item.byteCount == nil || item.byteCount == count else { throw PhotoReadError.invalidData }
        return Bucket(digest: transform(Data(sha.finalize())), size: count)
    }

    private struct StreamFailure: Error {
        let item: PhotoAsset
        let source: PhotoSourceID
        let reason: PhotoReadError
    }

    /// One cursor per original. A short read, extra bytes or a late error belong to that side alone.
    private struct Cursor {
        let asset: PhotoAsset
        let source: any PhotoSource
        var iterator: AsyncThrowingStream<Data, Error>.Iterator
        var buffer = Data()
        var received: Int64 = 0

        mutating func fill(_ detector: DuplicateDetector) async throws {
            do {
                while buffer.isEmpty {
                    try Task.checkCancellation()
                    guard let chunk = try await iterator.next() else {
                        guard received == asset.byteCount else { throw PhotoReadError.invalidData }
                        try await detector.validate(asset, source)
                        return
                    }
                    guard Int64(chunk.count) <= (asset.byteCount ?? 0) - received else { throw PhotoReadError.invalidData }
                    received += Int64(chunk.count)
                    buffer = chunk
                }
            } catch {
                try Task.checkCancellation()
                throw StreamFailure(item: asset, source: source.id, reason: .sanitized(error))
            }
        }
    }

    private func equal(_ a: PhotoAsset, _ left: any PhotoSource, _ b: PhotoAsset, _ right: any PhotoSource) async throws -> Bool {
        var x = Cursor(asset: a, source: left, iterator: await left.original(for: a.id, chunkSize: chunkSize).makeAsyncIterator())
        var y = Cursor(asset: b, source: right, iterator: await right.original(for: b.id, chunkSize: chunkSize).makeAsyncIterator())
        while true {
            try await x.fill(self)
            try await y.fill(self)
            let n = min(x.buffer.count, y.buffer.count)
            if n == 0 { return x.buffer.isEmpty && y.buffer.isEmpty }
            guard x.buffer.prefix(n) == y.buffer.prefix(n) else { return false }
            x.buffer = x.buffer.dropFirst(n)
            y.buffer = y.buffer.dropFirst(n)
        }
    }
}

private extension PhotoScanResult {
    mutating func reject(_ asset: PhotoAsset, from source: PhotoSourceID, reason: PhotoReadError) {
        unverified.insert(asset.id)
        unread[reason, default: 0] += 1
        if reason != .notLocal { summary.errors += 1 }
        if reason == .permissionDenied || reason == .disconnected { failures[source] = reason }
    }
}
