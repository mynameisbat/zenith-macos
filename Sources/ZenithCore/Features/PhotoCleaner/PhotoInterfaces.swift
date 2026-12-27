import CoreGraphics
import Foundation

enum PhotoReadError: Error, Equatable, Sendable {
    case permissionDenied, disconnected, notLocal, unavailable, invalidData

    static func sanitized(_ error: Error) -> Self {
        error as? Self ?? .unavailable
    }
}

enum PhotoAuthorization: Equatable, Sendable {
    case notDetermined, denied, restricted, limited(Set<PhotoAsset.ID>), authorized
}

/// Only an explicit user action receives the capability to prompt.
protocol PhotoAccess: Sendable {
    func requestAccess() async -> PhotoAuthorization
}

/// Read-only capability for scans. Producers must honour cancellation and avoid network downloads.
protocol PhotoSource: Sendable {
    var id: PhotoSourceID { get }
    func authorization() async -> PhotoAuthorization
    func videoAssets() async -> AsyncThrowingStream<PhotoAsset, Error>
    func assets() async -> AsyncThrowingStream<PhotoAsset, Error>
    func scanIssues() async -> PhotoScanSummary
    func metadata(for id: PhotoAsset.ID) async throws -> PhotoAsset
    func thumbnail(for id: PhotoAsset.ID, maxPixelSize: Int) async throws -> CGImage
    func original(for id: PhotoAsset.ID, chunkSize: Int) async -> AsyncThrowingStream<Data, Error>
}

extension PhotoSource {
    func videoAssets() async -> AsyncThrowingStream<PhotoAsset, Error> { await assets() }
    func scanIssues() async -> PhotoScanSummary { .init() }
}

struct PhotoIndexEntry: Sendable {
    let asset: PhotoAsset
    let analysis: PhotoAnalysis
}

protocol PhotoIndexStore: Sendable {
    func commit(_ entries: [PhotoIndexEntry], algorithm: Int, completed: Set<PhotoSourceID>) async throws
    func lookup(_ asset: PhotoAsset, algorithm: Int) async throws -> PhotoAnalysis?
    func save(_ analysis: PhotoAnalysis, for asset: PhotoAsset, algorithm: Int) async throws
    func invalidate(_ source: PhotoSourceID) async throws
    func storageBytes() async throws -> Int64
    func clear() async throws
}

protocol PhotoRemovalService: Sendable {
    func remove(_ plan: PhotoCleanupPlan) async throws -> PhotoCleanupResult
}

protocol PhotoClock: Sendable {
    func now() async -> Date
}
