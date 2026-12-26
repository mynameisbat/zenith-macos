import CoreGraphics
import Foundation
@testable import ZenithCore

actor ManualPhotoClock: PhotoClock {
    private var date = Date(timeIntervalSince1970: 0)
    func now() -> Date { date }
    func advance(by seconds: TimeInterval) { date.addTimeInterval(seconds) }
}

/// Each consumer pulls one element at a time. No background producer can buffer data past revocation.
private actor PhotoCursor {
    private var offset = 0

    func nextRange(count: Int, limit: Int) -> Range<Int>? {
        guard offset < count else { return nil }
        let start = offset
        offset += min(limit, count - start)
        return start..<offset
    }
}

actor FakePhotoSource: PhotoSource, PhotoAccess {
    let id: PhotoSourceID
    private let items: [PhotoAsset]
    private var originals: [PhotoAsset.ID: Data]
    private let chunkLimit: Int
    private let previews: [PhotoAsset.ID: Data]
    private var access: PhotoAuthorization
    private var promptAnswer: PhotoAuthorization = .denied
    private var failReopen: Set<PhotoAsset.ID> = []
    private var opened: Set<PhotoAsset.ID> = []

    func replaceOriginal(_ key: PhotoAsset.ID, with data: Data) { originals[key] = data }
    func failSecondRead(_ key: PhotoAsset.ID) { failReopen.insert(key) }
    private var connected = true
    private(set) var promptCount = 0

    init(id: PhotoSourceID, assets: [PhotoAsset], originals: [PhotoAsset.ID: Data],
         access: PhotoAuthorization = .notDetermined, previews: [PhotoAsset.ID: Data] = [:], chunkLimit: Int = .max) {
        self.chunkLimit = chunkLimit
        self.id = id
        items = assets.filter { $0.sources.contains(id) }
        self.originals = originals
        self.previews = previews
        self.access = access
    }

    func setPromptAnswer(_ answer: PhotoAuthorization) { promptAnswer = answer }
    func setAccess(_ access: PhotoAuthorization) { self.access = access }
    func disconnect() { connected = false }
    func authorization() -> PhotoAuthorization { access }

    func requestAccess() -> PhotoAuthorization {
        if access == .notDetermined {
            promptCount += 1
            access = promptAnswer
        }
        return access
    }

    private func visibleIDs() throws -> Set<PhotoAsset.ID>? {
        try Task.checkCancellation()
        guard connected else { throw PhotoReadError.disconnected }
        switch access {
        case .authorized: return nil
        case .limited(let ids): return ids
        default: throw PhotoReadError.permissionDenied
        }
    }

    func assets() -> AsyncThrowingStream<PhotoAsset, Error> {
        let cursor = PhotoCursor()
        return .init(unfolding: {
            while true {
                let range = await cursor.nextRange(count: self.items.count, limit: 1)
                let allowed = try await self.visibleIDs()
                guard let range else { return nil }
                let item = self.items[range.lowerBound]
                if allowed?.contains(item.id) != false { return item }
            }
        })
    }

    func metadata(for id: PhotoAsset.ID) throws -> PhotoAsset {
        guard try visibleIDs()?.contains(id) != false else { throw PhotoReadError.permissionDenied }
        guard let item = items.first(where: { $0.id == id }) else { throw PhotoReadError.unavailable }
        return item
    }

    func thumbnail(for id: PhotoAsset.ID, maxPixelSize: Int) throws -> CGImage {
        _ = try metadata(for: id)
        guard let data = previews[id] ?? originals[id] else { throw PhotoReadError.notLocal }
        guard maxPixelSize > 0, let image = ImageThumbnailService.shared.generateThumbnail(
            from: data, maxPixelDimension: maxPixelSize
        ) else { throw PhotoReadError.invalidData }
        return image
    }

    func original(for id: PhotoAsset.ID, chunkSize: Int) -> AsyncThrowingStream<Data, Error> {
        if failReopen.contains(id), !opened.insert(id).inserted {
            return .init { $0.finish(throwing: PhotoReadError.unavailable) }
        }
        let cursor = PhotoCursor()
        return .init(unfolding: {
            let original = await self.originals[id]
            let range = await cursor.nextRange(count: original?.count ?? 0, limit: max(1, min(self.chunkLimit, chunkSize)))
            _ = try await self.metadata(for: id)
            guard let data = original else { throw PhotoReadError.notLocal }
            guard chunkSize > 0, !data.isEmpty else { throw PhotoReadError.invalidData }
            guard let range else { return nil }
            let start = data.startIndex + range.lowerBound
            return data.subdata(in: start..<(start + range.count))
        })
    }
}

actor MemoryPhotoIndex: PhotoIndexStore {
    private struct Record {
        let asset: PhotoAsset
        let algorithm: Int
        let analysis: PhotoAnalysis
    }
    private var records: [PhotoAsset.ID: Record] = [:]

    func lookup(_ asset: PhotoAsset, algorithm: Int) -> PhotoAnalysis? {
        guard let record = records[asset.id], record.algorithm == algorithm,
              record.asset.protections == asset.protections,
              let merged = record.asset.mergingSources(of: asset) else { return nil }
        records[asset.id] = Record(asset: merged, algorithm: algorithm, analysis: record.analysis)
        return record.analysis
    }

    func save(_ analysis: PhotoAnalysis, for asset: PhotoAsset, algorithm: Int) {
        guard !asset.protections.contains(.unverified),
              case let .verified(digest, count) = analysis, digest.count == 32, count > 0,
              asset.byteCount == nil || asset.byteCount == count else { return }
        records[asset.id] = Record(asset: asset, algorithm: algorithm, analysis: analysis)
    }

    func commit(_ entries: [PhotoIndexEntry], algorithm: Int, completed: Set<PhotoSourceID>) throws {
        try Task.checkCancellation()
        let updates = entries.map { entry in
            entry.analysis == .pending ? lookup(entry.asset, algorithm: algorithm) : entry.analysis
        }
        for source in completed { invalidate(source) }
        for (entry, analysis) in zip(entries, updates) {
            if let analysis { save(analysis, for: entry.asset, algorithm: algorithm) }
        }
    }

    func invalidate(_ source: PhotoSourceID) {
        records = records.filter { !$0.value.asset.sources.contains(source) }
    }

    func storageBytes() -> Int64 { Int64(records.count) }
    func clear() { records.removeAll() }
}

actor RecordingPhotoRemoval: PhotoRemovalService {
    enum Failure: Error { case replayed, invalidResult }
    private(set) var calls: [PhotoCleanupPlan] = []
    private let outcomes: [PhotoAsset.ID: PhotoCleanupResult.Outcome]

    init(outcomes: [PhotoAsset.ID: PhotoCleanupResult.Outcome]) { self.outcomes = outcomes }

    func remove(_ plan: PhotoCleanupPlan) throws -> PhotoCleanupResult {
        guard !calls.contains(where: { $0.id == plan.id }) else { throw Failure.replayed }
        guard let result = PhotoCleanupResult(plan: plan, outcomes: outcomes) else { throw Failure.invalidResult }
        calls.append(plan)
        return result
    }
}
