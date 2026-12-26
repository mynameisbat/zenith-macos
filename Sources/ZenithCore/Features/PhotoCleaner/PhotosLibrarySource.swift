import CoreGraphics
import Foundation

struct PhotoLibraryRecord: Sendable {
    let local: String
    let name: String?
    let revision: String?
    let created: Date?
    let size: Int64?
    let protections: Set<PhotoProtection>
    var details = PhotoAsset.Details()
    var media = PhotoAsset.Media.photo
}

protocol PhotoLibraryClient: Sendable {
    var library: String { get }
    func status() async -> PhotoAuthorization
    func refreshedStatus() async -> PhotoAuthorization
    func prompt() async -> PhotoAuthorization
    func identifiers() async throws -> [String]
    func videoIdentifiers() async throws -> [String]
    func record(_ local: String) async throws -> PhotoLibraryRecord
    func preview(_ local: String, size: Int, network: Bool) async throws -> CGImage
    func bytes(_ local: String, network: Bool) async throws -> AsyncThrowingStream<Data, Error>
}

extension PhotoLibraryClient {
    func refreshedStatus() async -> PhotoAuthorization { await status() }
}

actor PhotosLibrarySource: PhotoSource, PhotoAccess {
    nonisolated let id: PhotoSourceID
    private let client: any PhotoLibraryClient
    private let hasUsageDescription: Bool
    private var prompt: Task<PhotoAuthorization, Never>?
    private var pending: ArraySlice<String>?
    private var issues = PhotoScanSummary()

    init(client: any PhotoLibraryClient, hasUsageDescription: Bool) {
        id = .library(client.library)
        self.client = client
        self.hasUsageDescription = hasUsageDescription
    }

    func authorization() async -> PhotoAuthorization {
        guard hasUsageDescription else { return .restricted }
        return await client.refreshedStatus()
    }

    func requestAccess() async -> PhotoAuthorization {
        let state = await authorization()
        guard state == .notDetermined else { return state }
        if let prompt { return await prompt.value }
        let request = Task { await client.prompt() }
        prompt = request
        let answer = await request.value
        prompt = nil
        return answer
    }

    private func allowed() async throws -> Set<PhotoAsset.ID>? {
        try Task.checkCancellation()
        guard hasUsageDescription else { throw PhotoReadError.permissionDenied }
        switch await client.status() {
        case .authorized: return nil
        case let .limited(ids): return ids
        default: throw PhotoReadError.permissionDenied
        }
    }

    private func check(_ key: PhotoAsset.ID) async throws -> String {
        guard case .library(client.library, let local) = key,
              try await allowed()?.contains(key) != false else { throw PhotoReadError.permissionDenied }
        return local
    }

    func scanIssues() async -> PhotoScanSummary { issues }

    func assets() -> AsyncThrowingStream<PhotoAsset, Error> { listing(videos: false) }
    func videoAssets() async -> AsyncThrowingStream<PhotoAsset, Error> { listing(videos: true) }

    private func listing(videos: Bool) -> AsyncThrowingStream<PhotoAsset, Error> {
        pending = nil
        issues = .init()
        return .init(unfolding: { try await self.next(videos: videos) })
    }

    private func next(videos: Bool) async throws -> PhotoAsset? {
        if pending == nil {
            _ = try await allowed()
            do {
                let ids = videos ? try await client.videoIdentifiers() : try await client.identifiers()
                pending = ids[...]
            }
            catch { throw PhotoReadError.sanitized(error) }
        }
        while let local = pending?.popFirst() {
            let key = PhotoAsset.ID.library(library: client.library, local: local)
            guard try await allowed()?.contains(key) != false else { continue }
            do { return try await metadata(for: key) }
            catch PhotoReadError.unavailable { issues.errors += 1 }
            catch PhotoReadError.invalidData { issues.unverified += 1 }
        }
        return nil
    }

    func metadata(for key: PhotoAsset.ID) async throws -> PhotoAsset {
        let local = try await check(key)
        let record: PhotoLibraryRecord
        do { record = try await client.record(local) }
        catch { throw PhotoReadError.sanitized(error) }
        guard record.local == local,
              let asset = PhotoAsset(id: key, sources: [id], revision: record.revision, name: record.name,
                                     media: record.media, createdAt: record.created, byteCount: record.size, protections: record.protections, details: record.details)
        else { throw PhotoReadError.invalidData }
        return asset
    }

    func thumbnail(for key: PhotoAsset.ID, maxPixelSize: Int) async throws -> CGImage {
        guard maxPixelSize > 0 else { throw PhotoReadError.invalidData }
        let local = try await check(key)
        do {
            let image = try await client.preview(local, size: maxPixelSize, network: false)
            _ = try await check(key)
            return image
        } catch { throw PhotoReadError.sanitized(error) }
    }

    func original(for key: PhotoAsset.ID, chunkSize: Int) async -> AsyncThrowingStream<Data, Error> {
        do {
            guard chunkSize > 0 else { throw PhotoReadError.invalidData }
            let local = try await check(key)
            let stream = try await client.bytes(local, network: false)
            let reader = PhotoByteReader(stream)
            return .init(unfolding: {
                do {
                    _ = try await self.check(key)
                    let chunk = try await reader.next(limit: chunkSize)
                    _ = try await self.check(key)
                    return chunk
                } catch { throw PhotoReadError.sanitized(error) }
            })
        } catch {
            return .init { $0.finish(throwing: PhotoReadError.sanitized(error)) }
        }
    }
}

/// Preserve PhotoKit's callback order. A large callback can supply multiple consumer reads.
private actor PhotoByteReader {
    private var iterator: AsyncThrowingStream<Data, Error>.Iterator
    private var remaining = Data()

    init(_ stream: AsyncThrowingStream<Data, Error>) {
        iterator = stream.makeAsyncIterator()
    }

    func next(limit: Int) async throws -> Data? {
        while remaining.isEmpty {
            var cursor = iterator
            let data = try await cursor.next(isolation: self)
            iterator = cursor
            guard let data else { return nil }
            remaining = data
        }
        let chunk = remaining.prefix(limit)
        remaining = remaining.dropFirst(chunk.count)
        return Data(chunk)
    }
}

extension PhotosLibrarySource {
    func submitDeletion(_ entries: [PhotoCleanupPlan.Entry]) async -> PhotoCleanupResult.Outcome {
        guard hasUsageDescription, let system = client as? SystemPhotoLibraryClient else { return .skipped }
        return await system.submitDeletion(entries)
    }
}
