import CoreGraphics
import Foundation
import Testing
@testable import ZenithCore

actor LibraryDouble: PhotoLibraryClient {
    let library = "test"
    var permission: PhotoAuthorization
    let answer: PhotoAuthorization
    private(set) var prompts = 0
    private(set) var requests: [Bool] = []
    private(set) var waiting = false
    private(set) var cancelled = false
    private var pending: AsyncThrowingStream<Data, Error>.Continuation?
    private let block: String?

    init(_ permission: PhotoAuthorization = .authorized, answer: PhotoAuthorization = .denied, block: String? = nil) {
        self.permission = permission
        self.answer = answer
        self.block = block
    }

    func status() -> PhotoAuthorization { permission }
    func set(_ value: PhotoAuthorization) { permission = value }
    func prompt() -> PhotoAuthorization {
        prompts += 1
        permission = answer
        return permission
    }

    func videoIdentifiers() -> [String] { [] }
    func identifiers() async throws -> [String] {
        if block == "list" {
            waiting = true
            try await Task.sleep(for: .seconds(4))
        }
        if block == "error" { throw NSError(domain: "private-ocr-path-ID", code: 1) }
        return block == nil ? ["a", "cloud", "complex"] : ["a"]
    }

    func record(_ local: String) -> PhotoLibraryRecord {
        .init(local: local, name: "private-ocr-path-ID.png", revision: "private-ocr-path-ID", created: nil,
              size: local == "cloud" || block == "unknownSize" ? nil : 5,
              protections: local == "complex" ? [.favorite, .livePhoto, .edited, .hidden, .shared, .referenced, .raw, .burst, .sidecar] : [])
    }

    func preview(_ local: String, size: Int, network: Bool) throws -> CGImage {
        requests.append(network)
        return try #require(ImageThumbnailService.shared.generateThumbnail(from: PhotoFixtures.f100().files[0].data,
                                                                         maxPixelDimension: size))
    }

    func bytes(_ local: String, network: Bool) -> AsyncThrowingStream<Data, Error> {
        if block == "revoke" { permission = .denied }
        requests.append(network)
        let (stream, send) = AsyncThrowingStream<Data, Error>.makeStream()
        if local == "cloud" {
            send.finish(throwing: PhotoReadError.notLocal)
        } else if block == "waiting" || block == "chunk" {
            send.onTermination = { [weak self] _ in Task { await self?.stopped() } }
            pending = send
            if block == "chunk" { send.yield(Data([1, 2])) }
            waiting = true
        } else {
            send.yield(Data([1, 2, 3]))
            if block != "short" { send.yield(Data([4, 5])) }
            send.finish()
        }
        return stream
    }

    func stopped() { cancelled = true }
    func late() { pending?.yield(Data([3, 4, 5])); pending?.finish() }
}

@Suite("PhotoKit adapter using an isolated library double")
struct PhotoLibrarySourceTests {
    @Test("CP-TEST-001: explicit prompt only, scoped listing, revocation and missing usage description")
    func permissions() async throws {
        let id = PhotoAsset.ID.library(library: "test", local: "a")
        let client = LibraryDouble(.notDetermined, answer: .limited([id]))
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        let before = try await scanPhotos([source])
        #expect(before.failures[source.id] == .permissionDenied)
        #expect(await client.prompts == 0)
        #expect(await source.requestAccess() == .limited([id]))
        _ = await source.requestAccess()
        #expect(await client.prompts == 1)
        let scan = try await scanPhotos([source])
        #expect(scan.assets.map(\.id) == [id])
        #expect(scan.limited.contains(source.id))
        await client.set(.restricted)
        await #expect(throws: PhotoReadError.permissionDenied) { try await source.metadata(for: id) }
        let other = LibraryDouble(.notDetermined)
        let unbundled = PhotosLibrarySource(client: other, hasUsageDescription: false)
        #expect(await unbundled.requestAccess() == .restricted)
        #expect(await other.prompts == 0)
    }

    @Test("CP-TEST-001: a denied library leaves the folder scan available")
    func independent() async throws {
        let tree = try PhotoTree()
        try tree.write("one.png")
        let folder = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let client = LibraryDouble(.denied)
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        #expect(await source.requestAccess() == .denied)
        let result = try await scanPhotos([source, folder])
        #expect(result.assets.compactMap(\.name) == ["one.png"])
        #expect(result.failures[source.id] == .permissionDenied)
        #expect(await client.prompts == 0)
    }

    @Test("CP-TEST-SAFE-09: preview never proves original availability, no network on either request")
    func localOnly() async throws {
        let client = LibraryDouble()
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        let cloud = PhotoAsset.ID.library(library: "test", local: "cloud")
        let thumb = try await source.thumbnail(for: cloud, maxPixelSize: 8)
        #expect(thumb.width <= 8)
        let result = try await scanPhotos([source])
        #expect(result.summary.unverified == 1)
        #expect(result.unverified.contains(cloud))
        #expect(result.assets.first { $0.id == cloud }?.byteCount == nil)
        let complex = try #require(result.assets.first { $0.id == .library(library: "test", local: "complex") })
        #expect(complex.protections.isSuperset(of: [.favorite, .livePhoto, .edited, .hidden, .shared, .referenced, .raw, .burst, .sidecar]))
        let flags = await client.requests
        #expect(flags.count >= 4)
        #expect(!flags.contains(true))
    }

    @Test("CP-TEST-001: ordered callbacks, chunk limit, revocation, incomplete bytes")
    func chunks() async throws {
        let id = PhotoAsset.ID.library(library: "test", local: "a")
        let client = LibraryDouble()
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        var bytes = Data()
        for try await part in await source.original(for: id, chunkSize: 2) {
            #expect(part.count <= 2)
            bytes.append(part)
        }
        #expect(bytes == Data([1, 2, 3, 4, 5]))
        var iterator = await source.original(for: id, chunkSize: 1).makeAsyncIterator()
        _ = try await iterator.next()
        await client.set(.denied)
        do { _ = try await iterator.next(); Issue.record("read after revocation") }
        catch { #expect(error as? PhotoReadError == .permissionDenied) }
        let short = PhotosLibrarySource(client: LibraryDouble(block: "short"), hasUsageDescription: true)
        let result = try await scanPhotos([short])
        #expect(result.unverified.contains(id))
        #expect(result.summary.errors == 1)
    }

    @Test("CP-TEST-001: purpose string for English and all localized bundles")
    func purpose() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("scripts/bundle_app.sh"), encoding: .utf8)
        #expect(script.contains("<key>NSPhotoLibraryUsageDescription</key>"))
        #expect(script.contains("<key>PHPhotoLibraryPreventAutomaticLimitedAccessAlert</key>"))
        for language in ["vi", "de", "es", "fr", "ja", "ko", "zh-Hans"] {
            let url = root.appendingPathComponent("Localization/\(language).lproj/InfoPlist.strings")
            let table = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: String]
            #expect(table?["NSPhotoLibraryUsageDescription"]?.isEmpty == false, "\(language)")
        }
    }
}

extension PhotoLibrarySourceTests {
    @Test("CP-TEST-SAFE-09: actual request options are offline, ambiguous resources are read-only")
    func nativePolicy() {
        #expect(!PhotoKitPolicy.resourceOptions().isNetworkAccessAllowed)
        #expect(!PhotoKitPolicy.previewOptions().isNetworkAccessAllowed)
        #expect(PhotoKitPolicy.protections(count: 1, raw: false).contains(.unverified))
        #expect(PhotoKitPolicy.protections(count: 2, raw: true).isSuperset(of: [.sidecar, .raw, .unverified]))
    }
}

extension PhotoLibrarySourceTests {
    @Test("CP-TEST-001: count a complete local resource even when dataSize is unavailable")
    func measuredSize() async throws {
        let source = PhotosLibrarySource(client: LibraryDouble(block: "unknownSize"), hasUsageDescription: true)
        let result = try await scanPhotos([source])
        #expect(result.assets.first?.byteCount == 5)
        #expect(result.unverified.isEmpty)
    }
}

extension PhotoLibrarySourceTests {
    @Test("CP-TEST-001: revocation purges already listed Photos metadata without dropping independent folders")
    func revokeDuringScan() async throws {
        let tree = try PhotoTree()
        try tree.write("remaining.png")
        let photos = PhotosLibrarySource(client: LibraryDouble(block: "revoke"), hasUsageDescription: true)
        let result = try await scanPhotos([photos, FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)])
        #expect(result.failures[photos.id] == .permissionDenied)
        #expect(result.assets.compactMap(\.name) == ["remaining.png"])
        #expect(result.unverified.isEmpty)
    }

    @Test("CP-TEST-SAFE-09: the adapter maps network, library switch and permission errors to safe codes")
    func errorMapping() {
        for (code, reason): (Int, PhotoReadError) in [(3164, .notLocal), (3143, .disconnected), (3311, .permissionDenied)] {
            let error = NSError(domain: "PHPhotosErrorDomain", code: code)
            #expect(PhotoKitPolicy.failure(error) == reason)
        }
        #expect(PhotoKitPolicy.failure(NSError(domain: "private-ocr-path-ID", code: 3164)) == .unavailable)
    }
}
