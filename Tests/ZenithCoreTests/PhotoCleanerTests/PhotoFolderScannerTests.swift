import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
@testable import ZenithCore

final class PhotoTree {
    let root: URL
    let png: Data
    let whitelist: CleanerWhitelistService

    init() throws {
        // The scanner intentionally rejects symlink ancestors, including /tmp and /var aliases.
        let base = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(base) }
        root = URL(fileURLWithPath: String(cString: base), isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        png = try PhotoFixtures.f100().files[0].data
        whitelist = CleanerWhitelistService(storageURL: root.appendingPathComponent("rules.json"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func write(_ relative: String, _ data: Data? = nil) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (data ?? png).write(to: url)
        return url
    }

    func encode(_ type: UTType) throws -> Data {
        let input = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let source = try #require(CGImageSourceCreateImageAtIndex(input, 0, nil))
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, source, nil)
        try #require(CGImageDestinationFinalize(dest))
        return data as Data
    }
}

func scanPhotos(_ sources: [any PhotoSource]) async throws -> PhotoScanResult {
    let coordinator = PhotoScanCoordinator()
    return try await coordinator.start(sources: sources).result.value
}

@Suite("Clean Photos folder source", .serialized)
struct PhotoFolderScannerTests {
    @Test("CP-TEST-002: valid images, Unicode, invalid bytes and immutable streamed originals")
    func recursive() async throws {
        let tree = try PhotoTree()
        let png = try tree.write("Ảnh/雪/אב/a.png")
        try tree.write("b.jpeg", tree.encode(.jpeg))
        try tree.write("c.tiff", tree.encode(.tiff))
        try tree.write("d.webp", Data(base64Encoded: "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==")!)
        try tree.write("empty.heic", Data())
        try tree.write("fake.jpg", Data("not an image".utf8))
        try tree.write("short.png", tree.png.prefix(32))
        try tree.write("note.txt", Data("ignored".utf8))
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let result = try await scanPhotos([source])
        #expect(Set(result.assets.compactMap(\.name)) == ["a.png", "b.jpeg", "c.tiff", "d.webp"])
        #expect(result.summary.errors == 3)
        let item = try #require(result.assets.first { $0.name == "a.png" })
        let preview = try await source.thumbnail(for: item.id, maxPixelSize: 6)
        #expect(preview.width <= 6)
        var bytes = Data()
        for try await chunk in await source.original(for: item.id, chunkSize: 13) {
            #expect(chunk.count <= 13)
            bytes.append(chunk)
        }
        #expect(bytes == tree.png)
        #expect(try Data(contentsOf: png) == tree.png)
    }

    @Test("CP-TEST-002: format policy includes ImageIO RAW and excludes unrelated media")
    func formats() {
        for ext in ["JPEG", "jpg", "png", "heic", "heif", "tif", "tiff", "webp", "DNG", "CR2", "NEF"] {
            #expect(PhotoFormat.supports(ext), "\(ext)")
        }
        #expect(PhotoFormat.isRaw("DNG"))
        #expect(!PhotoFormat.supports("gif"))
        #expect(!PhotoFormat.supports("mov"))
    }

    @Test("CP-TEST-004: media replacement during a stream invalidates the old source", arguments: ["SSD", "HDD", "USB"])
    func replaced(_ drive: String) async throws {
        let tree = try PhotoTree()
        try tree.write("\(drive)/a.png")
        let volume = Mutex("one")
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist,
            environment: .init(volume: { _ in volume.withLock { $0 } }))
        let items = try await scanPhotos([source])
        let item = try #require(items.assets.first)
        var stream = await source.original(for: item.id, chunkSize: 4).makeAsyncIterator()
        #expect(try await stream.next()?.count == 4)
        volume.withLock { $0 = "two" }
        do { _ = try await stream.next(); Issue.record("continued after remount") }
        catch { #expect(error as? PhotoReadError == .disconnected) }
        let again = try await scanPhotos([source])
        #expect(again.failures[source.id] == .disconnected)
        #expect(again.assets.isEmpty)
        let other = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist,
            environment: .init(volume: { _ in "two" }))
        #expect(other.id != source.id)
    }

    @Test("CP-TEST-016: skip protected subtrees, links, packages, sidecars and newly whitelisted reads")
    func exclusions() async throws {
        let tree = try PhotoTree()
        try tree.write("Keep/private.png")
        try tree.write("Ignore/me.png")
        try tree.write(".hidden/secret.png")
        try tree.write("Test.app/a.png")
        let kept = try tree.write("Keeper/ok.png")
        try tree.write("Keeper/ok.XMP", Data())
        let link = try tree.write("two.png")
        try FileManager.default.linkItem(at: link, to: tree.root.appendingPathComponent("another.png"))
        try FileManager.default.createSymbolicLink(at: tree.root.appendingPathComponent("shortcut.png"), withDestinationURL: kept)
        tree.whitelist.addPath(tree.root.appendingPathComponent("Keep").path)
        let opens = Mutex<[String]>([])
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist,
            excluding: [tree.root.appendingPathComponent("Ignore")],
            environment: .init(opened: { url in opens.withLock { $0.append(url.lastPathComponent) } }))
        let result = try await scanPhotos([source])
        #expect(result.assets.compactMap(\.name) == ["ok.png"])
        #expect(!opens.withLock { $0 }.contains("Keep"))
        #expect(!opens.withLock { $0 }.contains("Ignore"))
        let asset = try #require(result.assets.first)
        #expect(asset.protections.contains(.sidecar))
        tree.whitelist.addPath(kept.path)
        await #expect(throws: PhotoReadError.permissionDenied) { try await source.metadata(for: asset.id) }
    }

    @Test("LIST-18: a folder listed through a link is not offered when its real path is scanned")
    func listedThroughLink() async throws {
        let tree = try PhotoTree()
        try tree.write("Storage/keep/private.png")
        try tree.write("Storage/ok.png")
        let storage = tree.root.appendingPathComponent("Storage")
        let link = tree.root.appendingPathComponent("Dropbox")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: storage)
        tree.whitelist.addPath(link.appendingPathComponent("keep").path)
        let opens = Mutex<[String]>([])
        let source = try FolderPhotoSource(root: storage, whitelist: tree.whitelist,
            environment: .init(opened: { url in opens.withLock { $0.append(url.lastPathComponent) } }))
        let result = try await scanPhotos([source])
        #expect(result.assets.compactMap(\.name) == ["ok.png"])
        #expect(!opens.withLock { $0 }.contains("private.png"))
    }

    @Test("CP-TEST-SAFE-08: never enter a Photos package through a parent, a selected child or a link")
    func packages() async throws {
        let tree = try PhotoTree()
        let file = try tree.write("Photos Library.PhOtOsLiBrArY/originals/a.png")
        let inside = file.deletingLastPathComponent()
        let alias = tree.root.appendingPathComponent("pass")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: inside)
        let opens = Mutex<[String]>([])
        let env = PhotoFolderEnvironment(opened: { url in opens.withLock { $0.append(url.path) } })
        for url in [inside, inside.deletingLastPathComponent(), alias] {
            #expect(throws: PhotoReadError.permissionDenied) {
                try FolderPhotoSource(root: url, whitelist: tree.whitelist, environment: env)
            }
        }
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist, environment: env)
        let result = try await scanPhotos([source])
        #expect(result.assets.isEmpty)
        #expect(opens.withLock { $0 } == [tree.root.path])
    }

    @Test("CP-TEST-SAFE-09: dataless files are counted before any open")
    func placeholder() async throws {
        let tree = try PhotoTree()
        let missing = try tree.write("cloud.png")
        let opens = Mutex<[URL]>([])
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist, environment: .init(
            placeholder: { $0.path == missing.path }, opened: { url in opens.withLock { $0.append(url) } }))
        let result = try await scanPhotos([source])
        #expect(result.assets.isEmpty)
        #expect(result.summary.unverified == 1)
        #expect(!opens.withLock { $0 }.contains(missing))
    }
}

extension PhotoAssetTests {
    @Test("CP-TEST-003: overlapping and repeated roots, independent volumes and Photos")
    func overlapping() async throws {
        let library = PhotoSourceID.library("system")
        let libraryItem = PhotoAsset.ID.library(library: "system", local: "item")
        let tree = try PhotoTree()
        let url = try tree.write("inner/a.png")
        let parent = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let child = try FolderPhotoSource(root: url.deletingLastPathComponent(), whitelist: tree.whitelist)
        let usb = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist, environment: .init(volume: { _ in "usb" }))
        let asset = try #require(PhotoAsset(id: libraryItem, sources: [library], revision: "1", name: "a.png"))
        let photos = FakePhotoSource(id: library, assets: [asset], originals: [libraryItem: Data([1])], access: .authorized)
        let result = try await scanPhotos([parent, child, parent, usb, photos])
        #expect(result.assets.count == 3)
        #expect(result.assets.contains { $0.sources == [parent.id, child.id] })
        let reduced = try await scanPhotos([child])
        #expect(reduced.assets.count == 1)
        #expect(reduced.assets.first?.sources == [child.id])
    }
}

extension PhotoFolderScannerTests {
    @Test("CP-TEST-SAFE-08: a previously listed folder must not be followed into a package after a swap")
    func changedParent() async throws {
        let tree = try PhotoTree()
        let dir = try tree.write("regular/photo.png").deletingLastPathComponent()
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let scan = try await scanPhotos([source])
        let asset = try #require(scan.assets.first)
        let package = tree.root.appendingPathComponent("archive.photoslibrary")
        try FileManager.default.moveItem(at: dir, to: package)
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: package)
        await #expect(throws: PhotoReadError.permissionDenied) { try await source.metadata(for: asset.id) }
    }

    @Test("CP-TEST-016: identify an image by its bytes, never by the suffix alone")
    func disguised() async throws {
        let tree = try PhotoTree()
        try tree.write("non-photo.png", Data("%PDF-1.0".utf8))
        try tree.write("renamed.jpg")
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let result = try await scanPhotos([source])
        #expect(result.assets.compactMap(\.name) == ["renamed.jpg"])
        #expect(result.summary.errors == 1)
    }
}

extension PhotoFolderScannerTests {
    @Test("CP-TEST-016: protect the JPEG of a RAW pair even when the RAW cannot be decoded")
    func pairedRaw() async throws {
        let tree = try PhotoTree()
        try tree.write("pair.jpeg", tree.encode(.jpeg))
        try tree.write("pair.DNG", Data([0, 1]))
        let result = try await scanPhotos([FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)])
        #expect(result.assets.first?.protections.contains(.sidecar) == true)
        #expect(result.summary.errors == 1)
    }

    @Test("CP-TEST-016 CP-TEST-SAFE-12: a companion named after the whole file, as darktable and digiKam do, protects it",
          arguments: ["IMG_1.JPG.xmp", "img_1.jpg.XMP", "IMG_1.JPG.aae", "IMG_1.xmp"])
    func companionNames(_ companion: String) async throws {
        let tree = try PhotoTree()
        let jpeg = try tree.encode(.jpeg)
        try tree.write("a/IMG_1.JPG", jpeg)
        try tree.write("a/" + companion, Data("<x/>".utf8))
        // The same names in another folder, and a photo whose name only starts alike, are not its companions.
        try tree.write("b/IMG_1.JPG", jpeg)
        try tree.write("a/IMG_10.JPG", jpeg)
        let result = try await scanPhotos([FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)])
        let protected = result.assets.filter { $0.protections.contains(.sidecar) }.compactMap(\.details.path)
        #expect(protected == [tree.root.appendingPathComponent("a/IMG_1.JPG").path])
        #expect(result.assets.count == 3)
    }

    @Test("CP-TEST-003: the disk with the home folder is this Mac's own; one without a fixed internal disk under it is not")
    func ownDisk() async throws {
        let external = PhotoFolderEnvironment().external
        #expect(!external(URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)))
        // A file system of its own on every Mac, with no disk at all. Nothing in it is opened.
        #expect(external(URL(fileURLWithPath: "/dev", isDirectory: true)))
        #expect(external(URL(fileURLWithPath: "/no-such-folder", isDirectory: true)))

        let tree = try PhotoTree()
        try tree.write("a.png")
        for isExternal in [false, true] {
            let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist,
                                               environment: .init(external: { _ in isExternal }))
            #expect(try await scanPhotos([source]).assets.map(\.details.isExternal) == [isExternal])
        }
    }

    @Test("CP-TEST-SAFE-17: suppress private details on metadata lookup after a file provider error")
    func sanitizedMetadata() async throws {
        let tree = try PhotoTree()
        try tree.write("test.png")
        let fault = Mutex(false)
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist, environment: .init(
            placeholder: { _ in
                if fault.withLock({ $0 }) { throw NSError(domain: "private-ocr-path-ID", code: 123) }
                return false
            }))
        let result = try await scanPhotos([source])
        let item = try #require(result.assets.first)
        fault.withLock { $0 = true }
        await #expect(throws: PhotoReadError.unavailable) { try await source.metadata(for: item.id) }
    }
}

extension PhotoFolderScannerTests {
    @Test("CP-TEST-016: do not read after a file disappears or its identity changes")
    func changedFile() async throws {
        let tree = try PhotoTree()
        let file = try tree.write("changed.png")
        #expect(throws: PhotoReadError.permissionDenied) {
            try FolderPhotoSource(root: file, whitelist: tree.whitelist)
        }
        let folder = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let result = try await scanPhotos([folder])
        let key = try #require(result.assets.first?.id)
        try FileManager.default.moveItem(at: file, to: tree.root.appendingPathComponent("old.png"))
        await #expect(throws: PhotoReadError.unavailable) { try await folder.metadata(for: key) }
        try tree.write("changed.png")
        await #expect(throws: PhotoReadError.unavailable) { try await folder.thumbnail(for: key, maxPixelSize: 64) }
        await #expect(throws: PhotoReadError.unavailable) {
            for try await _ in await folder.original(for: key, chunkSize: 1024) {}
        }
    }
}
