import Foundation
import Photos
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import ZenithCore

/// Simulate only the OS calls, exercising the same permission, metadata and callback code as the app.
private final class TestPhotoKit: PhotoKitDriver, Sendable {
    let access = Mutex(PHAuthorizationStatus.notDetermined)
    let offline = Mutex(false)
    let cancelled = Mutex(false)
    let requests = Mutex<[Bool]>([])
    let behavior: String
    init(_ behavior: String = "ok") { self.behavior = behavior }

    var invalidated: Bool { offline.withLock { $0 } }
    func permission() -> PHAuthorizationStatus { access.withLock { $0 } }
    func requestPermission() async { access.withLock { $0 = .limited } }
    let visible = Mutex(["id"])
    func identifiers() throws -> [String] { visible.withLock { $0 } }

    func videoIdentifiers() throws -> [String] { ["clip"] }

    func image(_ local: String) throws -> PhotoKitImage {
        let resource = PhotoKitResource(type: .alternatePhoto, contentType: .rawImage, filename: "raw", dataSize: 3) {
            [self] options, receive, finish in
            requests.withLock { $0.append(options.isNetworkAccessAllowed) }
            switch behavior {
            case "cloud": finish(NSError(domain: PHPhotosErrorDomain, code: 3164))
            case "pending": break
            case "overflow": for _ in 0..<16 { receive(Data([0])) }
            default: receive(Data([1, 2, 3])); finish(nil)
            }
            return { [self] in cancelled.withLock { $0 = true } }
        }
        if local == "clip" {
            var movie = resource
            movie.type = behavior == "paired" ? .pairedVideo : .video
            movie.contentType = .quickTimeMovie
            return PhotoKitImage(resources: [movie], prefersRaw: false, favorite: false, live: false, adjusted: true,
                                 burst: false, shared: false, created: nil, modified: .distantPast, media: .video)
        }
        var jpeg = resource
        jpeg.type = .photo
        jpeg.contentType = .jpeg
        jpeg.filename = "jpeg"
        return PhotoKitImage(resources: behavior == "ambiguous" ? [jpeg, jpeg] : [jpeg, resource],
                             prefersRaw: behavior != "ambiguous", favorite: true, live: true, adjusted: true,
                             burst: true, shared: true, created: nil, modified: .distantPast, burstID: "series", isScreenshot: true)
    }

    func preview(_ local: String, size: Int, options: PHImageRequestOptions,
                 completion: @escaping @Sendable (CGImage?, Error?, Bool) -> Void) throws -> @Sendable () -> Void {
        requests.withLock { $0.append(options.isNetworkAccessAllowed) }
        if behavior == "cloud" { completion(nil, nil, true) }
        else {
            let data = try PhotoFixtures.f100().files[0].data
            completion(ImageThumbnailService.shared.generateThumbnail(from: data, maxPixelDimension: size), nil, false)
        }
        return { [self] in cancelled.withLock { $0 = true } }
    }
}

@Suite("System PhotoKit client with simulated OS callbacks")
struct PhotoKitDriverTests {
    @Test("CP-TEST-001: actual adapter gates permission, scopes IDs, chooses RAW and locks complex resources")
    func actualClient() async throws {
        let api = TestPhotoKit()
        let client = SystemPhotoLibraryClient(driver: api)
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        let key = PhotoAsset.ID.library(library: client.library, local: "id")
        #expect(await source.authorization() == .notDetermined)
        #expect(await source.requestAccess() == .limited([key]))
        let result = try await scanPhotos([source])
        let item = try #require(result.assets.first)
        #expect(item.name == "raw")
        #expect(item.details.burstID == "series")
        #expect(item.protections == [.unverified, .raw, .favorite, .livePhoto, .edited, .burst, .shared, .sidecar])
        #expect(result.summary.errors == 0)
        #expect(try await source.thumbnail(for: key, maxPixelSize: 8).width <= 8)
        #expect(api.requests.withLock { $0 } == [false, false])
        api.access.withLock { $0 = .denied }
        #expect(await source.authorization() == .denied)
        api.access.withLock { $0 = .authorized }
        #expect(await source.authorization() == .authorized)
        api.offline.withLock { $0 = true }
        #expect(await source.authorization() == .restricted)
        await #expect(throws: PhotoReadError.disconnected) { try await client.identifiers() }
    }

    @Test("CP-TEST-SAFE-09: never use another rendition or substitute a partial callback stream")
    func failurePaths() async throws {
        for behavior in ["cloud", "ambiguous", "overflow"] {
            let api = TestPhotoKit(behavior)
            api.access.withLock { $0 = .authorized }
            let client = SystemPhotoLibraryClient(driver: api)
            let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
            let result = try await scanPhotos([source])
            if behavior == "ambiguous" {
                #expect(result.assets.isEmpty)
                #expect(api.requests.withLock { $0.isEmpty })
            } else {
                #expect(result.summary.unverified == 1)
                if behavior == "cloud" {
                    await #expect(throws: PhotoReadError.notLocal) { try await client.preview("id", size: 8, network: false) }
                } else {
                    #expect(result.summary.errors == 1)
                }
            }
            await #expect(throws: PhotoReadError.permissionDenied) { try await client.bytes("id", network: true) }
        }
    }

    @Test("CP-TEST-014: cancellation reaches the PhotoKit request handle")
    func cancelsRequest() async throws {
        let api = TestPhotoKit("pending")
        api.access.withLock { $0 = .authorized }
        let client = SystemPhotoLibraryClient(driver: api)
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        let coordinator = PhotoScanCoordinator()
        let run = try await coordinator.start(sources: [source])
        for _ in 0..<150 {
            if !api.requests.withLock({ $0.isEmpty }) { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        await coordinator.cancel(run.id)
        #expect(await run.result.value.phase == .cancelled)
        #expect(api.cancelled.withLock { $0 })
    }
}

extension PhotoKitDriverTests {
    @Test("CP-TEST-001: a bundle without the Photos key cannot reach an authorization call")
    func noPurposeString() async throws {
        let tree = try PhotoTree()
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": UUID().uuidString],
                                                       format: .xml, options: 0)
        let url = try tree.write("NoPhotos.bundle/Contents/Info.plist", plist)
        let bundle = try #require(Bundle(url: url.deletingLastPathComponent().deletingLastPathComponent()))
        let source = PhotosLibrarySource.system(bundle: bundle)
        #expect(await source.authorization() == .restricted)
        #expect(await source.requestAccess() == .restricted)
        let result = try await scanPhotos([source])
        #expect(result.failures[source.id] == .permissionDenied)
    }
}

extension PhotoKitDriverTests {
    @Test("CP-TEST-SAFE-07: an authorized source with unresolved ownership cannot reach Photos changes")
    func rejectUnprovenWrite() async throws {
        let api = TestPhotoKit()
        api.access.withLock { $0 = .authorized }
        let client = SystemPhotoLibraryClient(driver: api)
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        let original = try await source.metadata(for: .library(library: client.library, local: "id"))
        let forged = try #require(PhotoAsset(id: original.id, sources: [source.id], revision: original.revision,
                                             name: nil, byteCount: 3))
        let keeper = try #require(PhotoAsset(id: .library(library: client.library, local: "other"), sources: [source.id],
                                             revision: "v1", name: nil, byteCount: 3))
        let entry = PhotoCleanupPlan.Entry(target: forged, keeper: keeper, digest: Data(repeating: 1, count: 32))
        #expect(await PhotoWriteAdapters.system.photos(source, [entry]) == .skipped)
        api.access.withLock { $0 = .denied }
        #expect(await PhotoWriteAdapters.system.photos(source, [entry]) == .skipped)
        #expect(api.requests.withLock { $0.isEmpty })
    }
}

extension PhotoScreenshotTests {
    @MainActor @Test("CP-TEST-201: PhotoKit screenshot subtype, protected and limited, local only")
    func libraryEvidence() async throws {
        let driver = TestPhotoKit()
        driver.access.withLock { $0 = .limited }
        let source = PhotosLibrarySource(client: SystemPhotoLibraryClient(driver: driver), hasUsageDescription: true)
        let model = PhotoCleanerModel()
        model.replaceSources([source])
        model.navigate(.screenshots)
        await model.scan()
        model.setAge(.undated)
        let shot = try #require(model.browseItems.first)
        #expect(shot.details.isScreenshot && shot.protections.contains(.unverified))
        #expect(driver.requests.withLock { !$0.contains(true) })
        driver.access.withLock { $0 = .denied }
        await model.refreshAccess()
        #expect(model.browseItems.isEmpty && model.sources.isEmpty)
    }
}

extension PhotoKitDriverTests {
    @Test("CP-TEST-208 CP-TEST-209: video resources stay offline and paired video is never standalone")
    func videos() async throws {
        for behavior in ["ok", "paired", "cloud"] {
            let api = TestPhotoKit(behavior)
            api.access.withLock { $0 = .authorized }
            let client = SystemPhotoLibraryClient(driver: api)
            let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
            #expect(try await client.videoIdentifiers() == ["clip"])
            if behavior != "paired" {
                #expect(try await client.record("clip").media == .video)
            }
            let result = try await PhotoScanCoordinator().start(sources: [source], videos: true).result.value
            if behavior == "paired" { #expect(result.assets.isEmpty) }
            else {
                let clip = try #require(result.assets.first, "\(behavior) \(result.summary) \(result.failures)")
                #expect(clip.media == .video && clip.protections.contains(.edited))
                #expect(result.unverified.contains(clip.id) == (behavior == "cloud"))
                #expect(api.requests.withLock { $0 } == [false])
            }
        }
    }
}

extension PhotoKitDriverTests {
    @Test("CP-TEST-203 CP-TEST-211: changed limited selection evicts previously authorized content")
    @MainActor func changeLimitedIDs() async throws {
        let driver = TestPhotoKit()
        driver.access.withLock { $0 = .limited }
        let source = PhotosLibrarySource(client: SystemPhotoLibraryClient(driver: driver), hasUsageDescription: true)
        let model = PhotoCleanerModel(writes: nil, coordinator: .init(contentAnalyzer: .init { _, _ in .empty }))
        model.replaceSources([source])
        model.navigate(.content)
        await model.scan()
        #expect(model.browseItems.count == 1)
        driver.visible.withLock { $0 = [] }
        await model.refreshAccess()
        #expect(model.browseItems.isEmpty && !model.hasContentScan)
    }
}

extension PhotoKitDriverTests {
    @Test("CP-TEST-211: ambiguous resources cannot prove that another original is missing")
    func incompleteLibrary() async throws {
        let driver = TestPhotoKit("ambiguous")
        driver.access.withLock { $0 = .authorized }
        let library = PhotosLibrarySource(client: SystemPhotoLibraryClient(driver: driver), hasUsageDescription: true)
        let file = try PhotoSamples.item("file")
        let source = try PhotoSamples.source([file], [Data([1,2,3])])
        let scan = try await PhotoSamples.scan([source,library])
        let comparison = try #require(scan.duplicates.comparison)
        #expect(!comparison.libraryComplete && comparison.missing(fromFiles: true).isEmpty)
        #expect(comparison.unverified == [file.id])
    }
}
