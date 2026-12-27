import AppKit
import Photos
import UniformTypeIdentifiers
import ZenithFoundation

enum PhotoKitPolicy {
    /// For listing the library and for looking one photo up again alike. PhotoKit leaves the lesser photos of a burst
    /// out unless asked: listed with one rule and looked up with another, each of them would count as an error.
    static func fetchOptions() -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeAllBurstAssets = true
        options.includeHiddenAssets = false
        return options
    }

    static func resourceOptions() -> PHAssetResourceRequestOptions {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        return options
    }

    static func previewOptions() -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        return options
    }

    static func protections(count: Int, raw: Bool) -> Set<PhotoProtection> {
        // The public API cannot prove independent ownership of a referenced file or shared library item.
        var flags: Set<PhotoProtection> = [.unverified]
        if count != 1 { flags.insert(.sidecar) }
        if raw { flags.insert(.raw) }
        return flags
    }

    static func failure(_ error: Error) -> PhotoReadError {
        let error = error as NSError
        guard error.domain == PHPhotosErrorDomain else {
            logUnexpected(error)
            return .unavailable
        }
        switch PHPhotosError.Code(rawValue: error.code) {
        case .networkAccessRequired: return .notLocal
        case .accessRestricted, .accessUserDenied: return .permissionDenied
        case .libraryVolumeOffline, .switchingSystemPhotoLibrary, .relinquishingLibraryBundleToWriter: return .disconnected
        default:
            logUnexpected(error)
            return .unavailable
        }
    }

    /// The code alone: a description can name a file, which no log of this feature may hold.
    private static func logUnexpected(_ error: NSError) {
        ZenithLog.logger(.photoCleaner).error("Photos did not give an original: \(error.domain, privacy: .public) \(error.code, privacy: .public)")
    }
}

extension PhotosLibrarySource {
    /// Creating a source neither prompts nor opens Photos. Access is requested separately by user intent.
    static func system(bundle: Bundle = .main) -> PhotosLibrarySource {
        let usage = bundle.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") as? String
        return PhotosLibrarySource(client: SystemPhotoLibraryClient(),
                                   hasUsageDescription: usage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
    }
}

/// The namespace lasts for one system-library session. Never reuse local IDs after a library switch.
actor SystemPhotoLibraryClient: PhotoLibraryClient {
    nonisolated let library = UUID().uuidString
    private let driver: any PhotoKitDriver
    private var listingVideos = false
    private var selection: Set<PhotoAsset.ID>?

    init(driver: any PhotoKitDriver = NativePhotoKitDriver()) {
        self.driver = driver
    }

    func status() -> PhotoAuthorization {
        if driver.invalidated { return .restricted }
        switch driver.permission() {
        case .notDetermined: return .notDetermined
        case .authorized: return .authorized
        case .limited:
            if selection == nil { _ = try? identifiers() }
            return .limited(selection ?? [])
        case .denied: return .denied
        default: return .restricted
        }
    }

    // Re-fetch the limited set at scan boundaries and foreground checks, never for every byte chunk.
    func refreshedStatus() async -> PhotoAuthorization {
        if driver.permission() == .limited {
            do { _ = try list(videos: listingVideos) }
            catch { selection = nil; return .restricted }
        }
        return status()
    }

    func prompt() async -> PhotoAuthorization {
        if driver.permission() == .notDetermined { await driver.requestPermission() }
        return status()
    }

    private func checkSession() throws {
        try Task.checkCancellation()
        let access = driver.permission()
        guard access == .authorized || access == .limited else { throw PhotoReadError.permissionDenied }
        guard !driver.invalidated else { throw PhotoReadError.disconnected }
    }

    func identifiers() throws -> [String] { try list(videos: false) }
    func videoIdentifiers() throws -> [String] { try list(videos: true) }

    private func list(videos: Bool) throws -> [String] {
        try checkSession()
        listingVideos = videos
        let ids = videos ? try driver.videoIdentifiers() : try driver.identifiers()
        if driver.permission() == .limited {
            selection = Set(ids.map { .library(library: library, local: $0) })
        } else { selection = nil }
        return ids
    }

    private func original(_ image: PhotoKitImage) throws -> PhotoKitResource {
        if image.media == .video {
            let clips = image.resources.filter { $0.type == .video }
            guard !image.live, clips.count == 1, let clip = clips.first,
                  clip.contentType == .quickTimeMovie || clip.contentType == .mpeg4Movie ||
                  clip.contentType.conforms(to: .movie) else { throw PhotoReadError.invalidData }
            return clip
        }
        let candidates = image.resources.filter { $0.type == .photo || $0.type == .alternatePhoto }
        let chosen = candidates.count == 1 ? candidates : candidates.filter {
            $0.contentType.conforms(to: .rawImage) == image.prefersRaw
        }
        guard chosen.count == 1, let resource = chosen.first,
              PhotoFormat.accepts(resource.contentType) else { throw PhotoReadError.invalidData }
        return resource
    }

    func record(_ local: String) throws -> PhotoLibraryRecord {
        try checkSession()
        let image = try driver.image(local)
        let photo = try original(image)
        let raw = image.resources.contains { $0.contentType.conforms(to: .rawImage) }
        var flags = PhotoKitPolicy.protections(count: image.resources.count, raw: raw)
        if image.favorite { flags.insert(.favorite) }
        if image.live { flags.insert(.livePhoto) }
        if image.adjusted || image.resources.contains(where: { $0.type == .adjustmentData }) { flags.insert(.edited) }
        if image.burst { flags.insert(.burst) }
        if image.shared { flags.insert(.shared) }
        let revision = image.modified.map { String($0.timeIntervalSinceReferenceDate.bitPattern) }
        return PhotoLibraryRecord(local: local, name: photo.filename, revision: revision, created: image.created,
                                  size: photo.dataSize.map { Int64($0) }, protections: flags,
                                  details: .init(width: image.width, height: image.height, format: photo.contentType.identifier,
                                                 burstID: image.burstID, isScreenshot: image.isScreenshot), media: image.media)
    }

    func preview(_ local: String, size: Int, network: Bool) async throws -> CGImage {
        guard !network, size > 0 else { throw PhotoReadError.permissionDenied }
        try checkSession()
        let (stream, output) = AsyncThrowingStream<CGImage, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let cancel = try driver.preview(local, size: size, options: PhotoKitPolicy.previewOptions()) { image, error, cloud in
            if let error { output.finish(throwing: PhotoKitPolicy.failure(error)) }
            else if let image {
                output.yield(image)
                output.finish()
            } else { output.finish(throwing: cloud ? PhotoReadError.notLocal : PhotoReadError.unavailable) }
        }
        output.onTermination = { @Sendable reason in
            if case .cancelled = reason { cancel() }
        }
        for try await image in stream {
            try checkSession()
            return image
        }
        throw PhotoReadError.unavailable
    }

    func bytes(_ local: String, network: Bool) throws -> AsyncThrowingStream<Data, Error> {
        guard !network else { throw PhotoReadError.permissionDenied }
        try checkSession()
        let photo = try original(driver.image(local))
        let gate = PhotoByteGate()
        let (stream, output) = AsyncThrowingStream<Data, Error>.makeStream(bufferingPolicy: .unbounded)
        let cancel = photo.start(PhotoKitPolicy.resourceOptions(), { data in
            // A piece that cannot be handed over must invalidate the entire read.
            guard gate.enter(data.count) else {
                output.finish(throwing: PhotoReadError.unavailable)
                return
            }
            // Copy before returning from PhotoKit's callback.
            output.yield(data.withUnsafeBytes { Data($0) })
        }, { error in
            if let error { output.finish(throwing: PhotoKitPolicy.failure(error)) }
            else { output.finish() }
        })
        output.onTermination = { @Sendable reason in
            gate.close()
            switch reason {
            case .finished(nil): break
            default: cancel()
            }
        }
        let reader = PhotoByteReader(stream)
        return .init(unfolding: {
            guard let piece = try await reader.next(limit: .max) else { return nil }
            gate.leave(piece.count)
            return piece
        })
    }
}

struct VerifiedPhotoKitTargets: Sendable {
    let ids: [String]
    fileprivate init(_ ids: [String]) { self.ids = ids }
}

extension SystemPhotoLibraryClient {
    func submitDeletion(_ entries: [PhotoCleanupPlan.Entry]) async -> PhotoCleanupResult.Outcome {
        guard !entries.isEmpty, !driver.invalidated, driver.permission() == .authorized else { return .skipped }
        var targets: [String] = []
        for entry in entries {
            for asset in [entry.target, entry.keeper] {
                guard case let .library(namespace, local) = asset.id, namespace == library,
                      let live = try? record(local), live.media == .photo, asset.media == .photo, live.revision == asset.revision,
                      live.protections == asset.protections, !live.protections.contains(.unverified),
                      asset.canWitness else { return .skipped }
                if asset.id == entry.target.id {
                    guard live.protections.isEmpty else { return .skipped }
                    targets.append(local)
                }
            }
        }
        // M2 deliberately marks all native records unverified until ownership can be proved.
        guard let native = driver as? NativePhotoKitDriver, targets.count == entries.count,
              Set(targets).count == targets.count else { return .skipped }
        return await native.deleteVerified(VerifiedPhotoKitTargets(targets))
    }
}
