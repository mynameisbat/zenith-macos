import CryptoKit
import Foundation
import ImageIO
import Testing
@testable import ZenithCore

struct PhotoSamples {
    static let root = PhotoSourceID.folder(volume: "ssd", root: "private-root")
    static let usb = PhotoSourceID.folder(volume: "usb", root: "other")
    static let photos = PhotoSourceID.library("library")

    static func item(_ key: String, source: PhotoSourceID = root, revision: String = "rev1",
                     size: Int64? = 3, locked: Set<PhotoProtection> = [], date: Date? = nil,
                     name: String? = nil, external: Bool = false) throws -> PhotoAsset {
        let id: PhotoAsset.ID
        switch source {
        case .folder(let volume, _): id = .file(volume: volume, resource: key)
        case .library(let namespace): id = .library(library: namespace, local: key)
        }
        return try #require(PhotoAsset(id: id, sources: [source], revision: revision, name: name ?? key,
                                      createdAt: date, byteCount: size, protections: locked,
                                      details: .init(isExternal: external)))
    }

    static func source(_ items: [PhotoAsset], _ contents: [Data?], chunk: Int = .max) throws -> FakePhotoSource {
        let id = try #require(items.first?.sources.first)
        let bytes = Dictionary(uniqueKeysWithValues: zip(items, contents).compactMap { item, data in
            data.map { (item.id, $0) }
        })
        return FakePhotoSource(id: id, assets: items, originals: bytes, access: .authorized, chunkLimit: chunk)
    }

    static func scan(_ sources: [any PhotoSource], index: (any PhotoIndexStore)? = nil,
                     detector: DuplicateDetector = .init()) async throws -> PhotoScanResult {
        let coordinator = PhotoScanCoordinator(index: index, detector: detector)
        return try await coordinator.start(sources: sources).result.value
    }

    static func names(_ result: PhotoScanResult) -> Set<Set<String>> {
        Set(result.duplicates.groups.map { Set($0.members.compactMap(\.name)) })
    }
}

@Suite("Exact originals", .serialized)
struct PhotoDuplicateDetectorTests {
    private typealias S = PhotoSamples

    @Test("CP-TEST-005 CP-TEST-NFR-01: F100 on disk and F1K split across roots, USB and Photos match independent manifests")
    func manifests() async throws {
        let tree = try PhotoTree()
        let f100 = try PhotoFixtures.f100()
        for file in f100.files { try tree.write("nested/" + file.name, file.data) }
        let parent = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let nested = try FolderPhotoSource(root: tree.root.appendingPathComponent("nested"), whitelist: tree.whitelist)
        let small = try await S.scan([parent, nested])
        func pairs(_ groups: Set<Set<String>>) -> Set<Set<String>> {
            Set(groups.flatMap { group in
                group.flatMap { a in group.filter { $0 > a }.map { b in Set([a, b]) } }
            })
        }
        func verify(_ result: PhotoScanResult, _ expected: Set<Set<String>>, count: Int) {
            let truth = pairs(expected), found = pairs(S.names(result))
            #expect(found.intersection(truth).count == count)
            #expect(found.subtracting(truth).isEmpty && truth.subtracting(found).isEmpty)
            #expect(result.failures.isEmpty && result.summary.unverified == 0 && result.summary.errors == 0)
        }
        verify(small, f100.groups, count: 65)
        #expect(small.assets.count == 100)
        #expect(S.names(small) == f100.groups)
        #expect(small.duplicates.metrics.comparisons == 29)

        var sources: [any PhotoSource] = [parent, nested]
        var expected = f100.groups
        for side in [S.usb, S.photos] {
            let blocks = try (side == S.usb ? 1..<5 : 5..<10).map { try PhotoFixtures.f100(block: $0) }
            let files = blocks.flatMap(\.files)
            for block in blocks { expected.formUnion(block.groups) }
            let assets = try files.map { try S.item($0.name, source: side, size: Int64($0.data.count)) }
            sources.append(try S.source(assets, files.map(\.data)))
        }
        let large = try await S.scan(sources)
        verify(large, expected, count: 650)
        #expect(large.assets.count == 1000)
        #expect(large.unverified.isEmpty)
        #expect(large.duplicates.groups.count == 210)
        #expect(S.names(large) == expected)
        #expect(large.duplicates.groups.reduce(0) { $0 + $1.members.count * ($1.members.count - 1) / 2 } == 650)
        #expect(large.duplicates.metrics.comparisons == 290)
    }

    @Test("CP-TEST-005: SHA-256 vector, varying chunk boundaries and a last-byte collision")
    func collision() async throws {
        let a = try S.item("a", name: "same"), b = try S.item("b", source: S.usb)
        let c = try S.item("c", name: "same"), d = try S.item("d")
        let abc = Data("abc".utf8), abd = Data("abd".utf8)
        let left = try S.source([a,c,d], [abc,abd,abd], chunk: 1)
        let right = try S.source([b], [abc], chunk: 2)
        let result = try await S.scan([left,right])
        #expect(result.duplicates.analyses[a.id] == .verified(digest: Data(SHA256.hash(data: abc)), byteCount: 3))
        let forced = DuplicateDetector(transform: { _ in Data(repeating: 7, count: 32) })
        let collided = try await S.scan([left,right], detector: forced)
        let classes = Set(collided.duplicates.groups.map { Set($0.members.map(\.id)) })
        #expect(classes == [Set([a.id,b.id]), Set([c.id,d.id])])
    }

    @Test("CP-TEST-005: re-elect the representative if it disappears on the comparison pass")
    func lostRepresentative() async throws {
        let items = try ["a","b","c"].map { try S.item($0) }
        let source = try S.source(items, Array(repeating: Data([1,2,3]), count: 3))
        await source.failSecondRead(items[0].id)
        let scan = try await S.scan([source])
        #expect(scan.unverified == [items[0].id])
        #expect(scan.summary.errors == 1)
        #expect(S.names(scan) == [Set(["b","c"])])
        #expect(scan.duplicates.analyses[items[0].id] == nil)
    }

    @Test("CP-TEST-005: metadata-only edits, resized images and one changed file on a warm scan")
    func realVariants() async throws {
        let tree = try PhotoTree()
        let input = try #require(CGImageSourceCreateWithData(tree.png as CFData, nil))
        func jpeg(_ tag: String, width: Int) throws -> Data {
            let options = [kCGImageSourceThumbnailMaxPixelSize: width,
                           kCGImageSourceCreateThumbnailFromImageAlways: true] as CFDictionary
            let image = try #require(CGImageSourceCreateThumbnailAtIndex(input, 0, options))
            let data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
            let exif = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: tag]] as CFDictionary
            CGImageDestinationAddImage(destination, image, exif)
            try #require(CGImageDestinationFinalize(destination))
            return data as Data
        }
        let x = try jpeg("abc", width: 16), y = try jpeg("xyz", width: 16)
        try #require(x.count == y.count && x != y)
        try tree.write("files/雪.jpg", x)
        try tree.write("files/copy.jpg", x)
        let target = try tree.write("files/tag.jpg", y)
        try tree.write("files/small.jpg", jpeg("abc", width: 8))
        let source = try FolderPhotoSource(root: tree.root.appendingPathComponent("files"), whitelist: tree.whitelist)
        let index = try SQLitePhotoIndex(directory: tree.root.appendingPathComponent("db"))
        let first = try await S.scan([source], index: index)
        #expect(first.assets.count == 4)
        #expect(S.names(first) == [Set(["雪.jpg","copy.jpg"])])
        try x.write(to: target, options: .atomic)
        let next = try await S.scan([source], index: index)
        #expect(next.duplicates.metrics.hashed == 1)
        #expect(next.duplicates.metrics.cacheHits >= 2)
        #expect(S.names(next) == [Set(["雪.jpg","copy.jpg","tag.jpg"])])
        #expect(try Data(contentsOf: target) == x)
    }

    @Test("CP-TEST-005: short, missing and empty streams do not supply evidence")
    func unavailable() async throws {
        let items = try ["a","b","c","d"].map { try S.item($0) }
        let result = try await S.scan([S.source(items, [Data([1,2]), Data([1,2]), nil, Data()])])
        #expect(result.duplicates.groups.isEmpty)
        #expect(result.unverified == Set(items.map(\.id)))
    }

    @Test("CP-TEST-005: skip unique known sizes but include unknown lengths and detect metadata changes")
    func sizes() async throws {
        let data = Data([1,2,3])
        let a = try S.item("a"), b = try S.item("b", size: nil)
        let modified = try S.item("tag", size: 4), resized = try S.item("resize", size: 2)
        let source = try S.source([a,b,modified,resized], [data,data,data + Data([4]),Data([1,2])])
        let result = try await S.scan([source])
        #expect(S.names(result) == [Set(["a","b"])])
        #expect(result.assets.first { $0.id == b.id }?.byteCount == 3)
        #expect(result.duplicates.metrics.hashed == 2)
        let unique = try await S.scan([S.source([a,modified,resized],[data,data + Data([4]),Data([1,2])])])
        #expect(unique.duplicates.metrics.hashed == 0)
    }
}

@Suite("Deterministic duplicate groups")
struct PhotoGroupingTests {
    private typealias S = PhotoSamples

    @Test("CP-TEST-006: 101 identical files need only 100 byte comparisons and a stable keeper")
    func ordering() async throws {
        let items = try (0...100).map { try S.item(String(format: "%03d", $0), date: Date(timeIntervalSince1970: Double(100 - $0))) }
        let bytes = Array<Data?>(repeating: Data([1,2,3]), count: 101)
        let first = try await S.scan([S.source(items, bytes)])
        let second = try await S.scan([S.source(items.reversed(), bytes)])
        let group = try #require(first.duplicates.groups.first)
        #expect(group.members.count == 101)
        #expect(group.keeper == items.last?.id)
        #expect(group.redundantBytes == 300)
        #expect(first.duplicates.groups.count == 1)
        #expect(first.duplicates.metrics.comparisons == 100)
        #expect(second.duplicates.metrics.comparisons == 100)
        #expect(second.duplicates.groups.first?.id == group.id)
        #expect(second.duplicates.groups.first?.members == group.members)
    }

    @Test("CP-TEST-006: protected keeper, stable ties, group version and descending eligible bytes")
    func keeper() async throws {
        let a = try S.item("a"), b = try S.item("b", locked: [.favorite])
        let c = try S.item("c"), d = try S.item("d"), e = try S.item("e")
        let x = Data([1,1,1]), y = Data([2,2,2])
        let result = try await S.scan([S.source([a,b,e,d,c],[x,x,y,y,y])])
        #expect(result.duplicates.groups.map(\.keeper) == [c.id, b.id])
        #expect(result.duplicates.groups.map(\.redundantBytes) == [6,3])
        let newA = try S.item("a", revision: "r2")
        let next = try await S.scan([S.source([newA,b],[x,x])])
        #expect(next.duplicates.groups.first?.id != result.duplicates.groups.last?.id)
        let allLocked = try await S.scan([S.source([S.item("x", locked: [.unverified]), S.item("y", locked: [.shared])],[x,x])])
        #expect(allLocked.duplicates.groups.first?.redundantBytes == 0)
    }

    @Test("CP-TEST-006 CP-TEST-SAFE-04: a copy on this Mac is kept before an older or a protected one on a drive")
    func macBeforeDrive() async throws {
        func date(_ year: Double) -> Date { Date(timeIntervalSince1970: year * 31_536_000) }
        let bytes = Data([1,2,3])
        /// The kept copy, and the copies that may be removed.
        func outcome(mac: [PhotoAsset], drive: [PhotoAsset]) async throws -> (kept: String?, removable: Set<String>) {
            let result = try await S.scan([S.source(mac, mac.map { _ in bytes }), S.source(drive, drive.map { _ in bytes })])
            let policy = PhotoSelectionPolicy(result), group = try #require(result.duplicates.groups.first)
            #expect(result.duplicates.groups.count == 1 && group.members.count == mac.count + drive.count)
            #expect(group.members.first?.id == group.keeper)
            return (group.members.first?.name, Set(group.members.filter { policy.maySelect($0.id) }.compactMap(\.name)))
        }
        let mac = try S.item("mac", date: date(50)), newer = try S.item("newer", date: date(51))
        let old = try S.item("old", source: S.usb, date: date(30), external: true)
        let locked = try S.item("locked", source: S.usb, locked: [.sidecar], date: date(30), external: true)

        #expect(try await outcome(mac: [mac], drive: [old]) == ("mac", ["old"]))
        #expect(try await outcome(mac: [mac], drive: [locked]) == ("mac", []))
        #expect(try await outcome(mac: [newer, mac], drive: [locked, old]) == ("mac", ["newer", "old"]))
        // A protected copy on the Mac still comes before an unprotected older one there.
        let edited = try S.item("edited", locked: [.edited], date: date(51))
        #expect(try await outcome(mac: [mac, edited], drive: [old]) == ("edited", ["mac", "old"]))
        // A copy that cannot be verified proves nothing: the drive's is kept, and the Mac's stays locked.
        let unread = try S.item("unread", locked: [.unverified], date: date(50))
        let other = try S.item("other", source: S.usb, date: date(31), external: true)
        #expect(try await outcome(mac: [unread], drive: [other, old]) == ("old", ["other"]))
    }
}

@Suite("Read-only cross-source comparison")
struct PhotoSourceComparisonTests {
    private typealias S = PhotoSamples

    @Test("CP-TEST-017: one cross-source match per byte class and no mixed removal targets")
    func both() async throws {
        let a = try S.item("a"), b = try S.item("b"), c = try S.item("c")
        let p = try S.item("p", source: S.photos, size: nil), q = try S.item("q", source: S.photos)
        let bytes = Data([1,2,3])
        let folders = try S.source([a,b,c],[bytes,bytes,Data([1,2,4])])
        let photos = try S.source([p,q],[bytes,Data([1,2,5])], chunk: 2)
        let scan = try await S.scan([folders,photos])
        let report = try #require(scan.duplicates.comparison)
        #expect(report.matches == [Set([a.id,b.id,p.id])])
        #expect(report.notFound == [c.id,q.id])
        #expect(report.unverified.isEmpty)
        #expect(scan.duplicates.groups.map { Set($0.members.map(\.id)) } == [Set([a.id,b.id])])
        let pair = try await S.scan([S.source([a],[bytes]),S.source([p],[bytes])])
        #expect(pair.duplicates.groups.isEmpty)
        #expect(pair.duplicates.comparison?.matches.count == 1)
        #expect(try await S.scan([folders]).duplicates.comparison == nil)
    }

    @Test("CP-TEST-017: cloud-only or limited results never prove absence on the other side")
    func partial() async throws {
        let a = try S.item("a"), b = try S.item("b", source: S.photos), c = try S.item("c", source: S.photos)
        let files = try S.source([a],[Data([1,2,3])])
        let photos = try S.source([b,c],[Data([4,5,6]),nil])
        let result = try await S.scan([files,photos])
        #expect(result.duplicates.comparison?.unverified == [a.id,c.id])
        #expect(result.duplicates.comparison?.notFound == [b.id])
        await photos.setAccess(.limited([b.id]))
        let next = try await S.scan([files,photos])
        #expect(next.duplicates.comparison?.unverified == [a.id])
        #expect(next.duplicates.comparison?.notFound == [b.id])
    }
}
