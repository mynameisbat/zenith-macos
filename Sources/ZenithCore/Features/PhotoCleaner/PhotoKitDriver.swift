import AppKit
import Synchronization
import Photos
import UniformTypeIdentifiers

// These values stay inside the client actor. Only PhotoLibraryRecord and byte chunks cross its boundary.
struct PhotoKitResource {
    var type: PHAssetResourceType
    var contentType: UTType
    var filename: String?
    let dataSize: Int?
    let start: (PHAssetResourceRequestOptions, @escaping @Sendable (Data) -> Void,
                @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void
}

struct PhotoKitImage {
    let resources: [PhotoKitResource]
    let prefersRaw: Bool
    let favorite: Bool
    let live: Bool
    let adjusted: Bool
    let burst: Bool
    let shared: Bool
    let created: Date?
    let modified: Date?
    var width: Int?
    var height: Int?
    var burstID: String?
    var isScreenshot = false
    var media = PhotoAsset.Media.photo
}

protocol PhotoKitDriver: Sendable {
    var invalidated: Bool { get }
    func permission() -> PHAuthorizationStatus
    func requestPermission() async
    func identifiers() throws -> [String]
    func videoIdentifiers() throws -> [String]
    func image(_ local: String) throws -> PhotoKitImage
    func preview(_ local: String, size: Int, options: PHImageRequestOptions,
                 completion: @escaping @Sendable (CGImage?, Error?, Bool) -> Void) throws -> @Sendable () -> Void
}

private final class LibraryAvailability: NSObject, PHPhotoLibraryAvailabilityObserver, Sendable {
    let invalidated = Mutex(false)
    func photoLibraryDidBecomeUnavailable(_ photoLibrary: PHPhotoLibrary) {
        invalidated.withLock { $0 = true }
    }
}

/// This is the only boundary that touches the system library. Observe it lazily, after authorization.
final class NativePhotoKitDriver: PhotoKitDriver, Sendable {
    private let observer = LibraryAvailability()
    private let registered = Mutex(false)
    var invalidated: Bool { observer.invalidated.withLock { $0 } }

    deinit {
        if registered.withLock({ $0 }) { PHPhotoLibrary.shared().unregisterAvailabilityObserver(observer) }
    }

    func permission() -> PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }

    func requestPermission() async {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    private func ensureAvailable() throws {
        registered.withLock { active in
            if !active {
                PHPhotoLibrary.shared().register(observer)
                active = true
            }
        }
        guard !invalidated, PHPhotoLibrary.shared().unavailabilityReason == nil else {
            throw PhotoReadError.disconnected
        }
    }

    func identifiers() throws -> [String] { try list(.image) }
    func videoIdentifiers() throws -> [String] { try list(.video) }

    private func list(_ media: PHAssetMediaType) throws -> [String] {
        try ensureAvailable()
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        options.includeHiddenAssets = false
        let assets = PHAsset.fetchAssets(with: media, options: options)
        var ids: [String] = []
        ids.reserveCapacity(assets.count)
        for index in 0..<assets.count {
            try Task.checkCancellation()
            ids.append(autoreleasepool { assets.object(at: index).localIdentifier })
        }
        return ids
    }

    private func fetch(_ local: String) throws -> PHAsset {
        try ensureAvailable()
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [local], options: nil).firstObject,
              (asset.mediaType == .image || asset.mediaType == .video), !asset.isHidden else { throw PhotoReadError.unavailable }
        return asset
    }

    func image(_ local: String) throws -> PhotoKitImage {
        let asset = try fetch(local)
        let resources = PHAssetResource.assetResources(for: asset).map { resource in
            PhotoKitResource(type: resource.type, contentType: resource.contentType,
                             filename: resource.filename, dataSize: resource.dataSize) { options, receive, finish in
                let manager = PHAssetResourceManager.default()
                let request = manager.requestData(for: resource, options: options,
                                                  dataReceivedHandler: receive, completionHandler: finish)
                return { manager.cancelDataRequest(request) }
            }
        }
        return PhotoKitImage(resources: resources, prefersRaw: asset.mediaType == .image && asset.originalResourceChoice == .raw,
                             favorite: asset.isFavorite, live: asset.mediaSubtypes.contains(.photoLive),
                             adjusted: asset.hasAdjustments, burst: asset.burstIdentifier != nil || asset.representsBurst,
                             shared: asset.sourceType.contains(.typeCloudShared),
                             created: asset.creationDate, modified: asset.modificationDate,
                             width: asset.pixelWidth, height: asset.pixelHeight, burstID: asset.burstIdentifier,
                             isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                             media: asset.mediaType == .video ? .video : .photo)
    }

    func preview(_ local: String, size: Int, options: PHImageRequestOptions,
                 completion: @escaping @Sendable (CGImage?, Error?, Bool) -> Void) throws -> @Sendable () -> Void {
        let asset = try fetch(local)
        let request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: size, height: size),
                                                           contentMode: .aspectFit, options: options) { image, info in
            completion(image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                       info?[PHImageErrorKey] as? Error, info?[PHImageResultIsInCloudKey] as? Bool == true)
        }
        return { PHImageManager.default().cancelImageRequest(request) }
    }
}

extension NativePhotoKitDriver {
    func deleteVerified(_ targets: VerifiedPhotoKitTargets) async -> PhotoCleanupResult.Outcome {
        let identifiers = targets.ids
        guard !identifiers.isEmpty, !Task.isCancelled, permission() == .authorized, !invalidated else { return .skipped }
        do {
            let assets = try identifiers.map { try fetch($0) }
            guard assets.map(\.localIdentifier) == identifiers,
                  assets.allSatisfy({ $0.mediaType == .image && $0.canPerform(.delete) && !$0.isFavorite && !$0.hasAdjustments &&
                      !$0.mediaSubtypes.contains(.photoLive) && !$0.sourceType.contains(.typeCloudShared) &&
                      $0.burstIdentifier == nil && !$0.representsBurst }),
                  !invalidated, permission() == .authorized, !Task.isCancelled else { return .skipped }
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            return .processed
        } catch let error as NSError {
            if error.domain == PHPhotosErrorDomain && error.code == PHPhotosError.Code.userCancelled.rawValue {
                return .cancelled
            }
            if error is PhotoReadError { return .skipped }
            return .unknown
        }
    }
}
