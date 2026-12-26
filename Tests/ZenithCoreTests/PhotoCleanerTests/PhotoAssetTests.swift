import Foundation
import ImageIO
import Testing
@testable import ZenithCore

@Suite("Clean Photos M1 contracts")
struct PhotoAssetTests {
    private let root = PhotoSourceID.folder(volume: "ssd", root: "pictures")
    private let nested = PhotoSourceID.folder(volume: "ssd", root: "pictures/trips")
    private let library = PhotoSourceID.library("system")
    private let first = PhotoAsset.ID.file(volume: "ssd", resource: "a")
    private let second = PhotoAsset.ID.file(volume: "ssd", resource: "b")
    private let libraryItem = PhotoAsset.ID.library(library: "system", local: "a")

    private func file(_ id: PhotoAsset.ID, roots: Set<PhotoSourceID>? = nil, revision: String = "v1") throws -> PhotoAsset {
        try #require(PhotoAsset(id: id, sources: roots ?? [root], revision: revision, name: "ảnh.jpg", byteCount: 4))
    }

    @Test("M1-01: overlapping folders share an identity, independent of name, root or version")
    func identity() throws {
        let a = try file(first)
        let b = try file(first, roots: [nested], revision: "v2")
        #expect(a.id == b.id)
        #expect(a.revision != b.revision)
        let joined = try #require(a.mergingSources(of: file(first, roots: [nested])))
        #expect(joined.sources == [root, nested])
        #expect(a.mergingSources(of: b) == nil)
        #expect(try a.mergingSources(of: file(second)) == nil)
        #expect(a.id != .file(volume: "usb", resource: "a"))
        #expect(a.id != libraryItem)
        #expect(libraryItem != .library(library: "other", local: "a"))
    }

    @Test("M1-02: reject empty, mismatched and mixed sources, retain unknown sizes")
    func boundaries() throws {
        for roots: Set<PhotoSourceID> in [[], [library], [root, library], [.folder(volume: "usb", root: "pictures")]] {
            #expect(PhotoAsset(id: first, sources: roots, revision: "1", name: "x") == nil)
        }
        #expect(PhotoAsset(id: first, sources: [root], revision: "1", name: "x", byteCount: -1) == nil)
        let item = try #require(PhotoAsset(id: libraryItem, sources: [library], revision: nil, name: nil))
        #expect(item.byteCount == nil)
        #expect(item.protections.contains(.unverified))
    }

    @Test("M1-03: a group needs distinct members, a present keeper and one removal scope")
    func group() throws {
        let a = try file(first)
        let b = try file(second, roots: [nested])
        let c = try #require(PhotoAsset(id: libraryItem, sources: [library], revision: "1", name: nil))
        #expect(PhotoGroup(members: [a, b], keeper: first, kind: .exact) != nil)
        #expect(PhotoGroup(members: [a, a], keeper: first, kind: .exact) == nil)
        #expect(PhotoGroup(members: [a, b], keeper: libraryItem, kind: .exact) == nil)
        #expect(PhotoGroup(members: [a, c], keeper: first, kind: .exact) == nil)
        #expect(PhotoGroup(members: [a], keeper: first, kind: .exact) == nil)
    }

    @Test("M1-04: reads cannot prompt, and a limited grant applies to every read")
    func permissions() async throws {
        let asset = try #require(PhotoAsset(id: libraryItem, sources: [library], revision: "1", name: nil))
        let source = FakePhotoSource(id: library, assets: [asset], originals: [libraryItem: Data([1])])
        let reader: any PhotoSource = source
        await #expect(throws: PhotoReadError.permissionDenied) { try await reader.metadata(for: libraryItem) }
        #expect(await source.promptCount == 0)
        await source.setPromptAnswer(.limited([libraryItem]))
        let permissions: any PhotoAccess = source
        #expect(await permissions.requestAccess() == .limited([libraryItem]))
        _ = await permissions.requestAccess()
        #expect(await source.promptCount == 1)
        #expect(try await reader.metadata(for: libraryItem) == asset)
        await source.setAccess(.limited([]))
        var iterator = await reader.assets().makeAsyncIterator()
        #expect(try await iterator.next() == nil)
        await #expect(throws: PhotoReadError.permissionDenied) { try await reader.metadata(for: libraryItem) }
        await #expect(throws: PhotoReadError.permissionDenied) { try await reader.thumbnail(for: libraryItem, maxPixelSize: 32) }
    }

    @Test("M1-05: read chunks in order and stop immediately on revocation")
    func stream() async throws {
        let a = try file(first)
        let source = FakePhotoSource(id: root, assets: [a], originals: [first: Data([1, 2, 3, 4])], access: .authorized)
        let reader: any PhotoSource = source
        var entries = await reader.assets().makeAsyncIterator()
        #expect(try await entries.next() == a)
        #expect(try await entries.next() == nil)
        var chunks = await reader.original(for: first, chunkSize: 3).makeAsyncIterator()
        #expect(try await chunks.next() == Data([1, 2, 3]))
        #expect(try await chunks.next() == Data([4]))
        #expect(try await chunks.next() == nil)
        var interrupted = await reader.original(for: first, chunkSize: 2).makeAsyncIterator()
        _ = try await interrupted.next()
        await source.setAccess(.denied)
        do {
            _ = try await interrupted.next()
            Issue.record("read after revocation")
        } catch {
            #expect(error as? PhotoReadError == .permissionDenied)
        }
    }

    @Test("M1-06: distinguish local preview, unavailable original and disconnected drive")
    func unavailable() async throws {
        let a = try file(first)
        let image = try PhotoFixtures.f100().files[0].data
        let source = FakePhotoSource(id: root, assets: [a], originals: [:], access: .authorized, previews: [first: image])
        let thumbnail = try await source.thumbnail(for: first, maxPixelSize: 8)
        #expect(max(thumbnail.width, thumbnail.height) <= 8)
        await #expect(throws: PhotoReadError.notLocal) {
            for try await _ in await source.original(for: first, chunkSize: 8) {}
        }
        await source.disconnect()
        await #expect(throws: PhotoReadError.disconnected) { try await source.metadata(for: first) }
    }

    @Test("M1-07: the fake index invalidates by version, algorithm and source, the clock is deterministic")
    func cacheAndClock() async throws {
        let clock = ManualPhotoClock()
        let start = await clock.now()
        await clock.advance(by: 60)
        #expect(await clock.now() == start.addingTimeInterval(60))
        let store: any PhotoIndexStore = MemoryPhotoIndex()
        let asset = try file(first)
        let value = PhotoAnalysis.verified(digest: Data(repeating: 1, count: 32), byteCount: 4)
        try await store.save(value, for: asset, algorithm: 1)
        #expect(try await store.lookup(asset, algorithm: 1) == value)
        #expect(try await store.lookup(asset, algorithm: 2) == nil)
        #expect(try await store.lookup(file(first, revision: "v2"), algorithm: 1) == nil)
        try await store.invalidate(library)
        #expect(try await store.lookup(asset, algorithm: 1) == value)
        try await store.invalidate(root)
        #expect(try await store.lookup(asset, algorithm: 1) == nil)
    }

    @Test("M1-08: a review plan rejects cross-source, duplicated, protected and conflicting targets")
    func plans() throws {
        let a = try file(first)
        let b = try file(second)
        let c = try #require(PhotoAsset(id: libraryItem, sources: [library], revision: "1", name: nil))
        let protected = try #require(PhotoAsset(id: second, sources: [root], revision: "1", name: nil, byteCount: 4, protections: [.raw]))
        let digest = Data(repeating: 4, count: 32)
        let ab = PhotoCleanupPlan.Entry(target: a, keeper: b, digest: digest)
        let ba = PhotoCleanupPlan.Entry(target: b, keeper: a, digest: digest)
        for entries: [PhotoCleanupPlan.Entry] in [[], [ab, ab], [ab, ba],
            [.init(target: a, keeper: a, digest: digest)], [.init(target: a, keeper: c, digest: digest)],
            [.init(target: protected, keeper: a, digest: digest)], [.init(target: b, keeper: a, digest: Data())]] {
            #expect(PhotoCleanupPlan(scanID: UUID(), entries: entries) == nil)
        }
    }

    @Test("M1-09: fake removal records a single plan, reports failure, never changes originals")
    func removal() async throws {
        let a = try file(first), b = try file(second)
        let plan = try #require(PhotoCleanupPlan(scanID: UUID(), entries: [
            .init(target: b, keeper: a, digest: Data(repeating: 1, count: 32))
        ]))
        let fake = RecordingPhotoRemoval(outcomes: [second: .failed])
        let writer: any PhotoRemovalService = fake
        let original = Data([1, 2, 3, 4])
        let reader = FakePhotoSource(id: root, assets: [a, b], originals: [first: original, second: original], access: .authorized)
        #expect(plan.byteCount == 4)
        #expect(plan.scope == .files)
        let result = try await writer.remove(plan)
        #expect(result.outcomes == [second: .failed])
        #expect(result.processedBytes == 0)
        await #expect(throws: RecordingPhotoRemoval.Failure.replayed) { try await writer.remove(plan) }
        #expect(await fake.calls == [plan])
        for id in [first, second] {
            var stream = await reader.original(for: id, chunkSize: 4).makeAsyncIterator()
            #expect(try await stream.next() == original)
        }
    }

    @Test("M1-10: F100 decodes, has the independent 21-group oracle and is reproducible")
    func fixture() throws {
        let fixture = try PhotoFixtures.f100()
        #expect(fixture.files.count == 100)
        #expect(Set(fixture.files.map(\.name)).count == 100)
        #expect(fixture.files == (try PhotoFixtures.f100().files))
        let buckets = Dictionary(grouping: fixture.files, by: \.data)
        let groups = buckets.values.filter { $0.count > 1 }
        #expect(Set(groups.map { Set($0.map(\.name)) }) == fixture.groups)
        #expect(groups.count == 21)
        #expect(groups.reduce(0) { $0 + $1.count - 1 } == 29)
        #expect(groups.reduce(0) { $0 + $1.count * ($1.count - 1) / 2 } == 65)
        #expect(buckets.count == 71)
        #expect(groups.filter { $0.count == 2 }.count == 20)
        #expect(groups.filter { $0.count == 10 }.count == 1)
        for file in fixture.files {
            let source = try #require(CGImageSourceCreateWithData(file.data as CFData, nil))
            #expect(CGImageSourceCreateImageAtIndex(source, 0, nil) != nil)
        }
    }

    @Test("M1-11: repeated keepers require consistent evidence and outcomes cover exactly the reviewed targets")
    func multipleTargets() async throws {
        let a = try file(first), b = try file(second)
        let c = try file(.file(volume: "ssd", resource: "c"))
        let digest = Data(repeating: 1, count: 32)
        let ab = PhotoCleanupPlan.Entry(target: b, keeper: a, digest: digest)
        let ac = PhotoCleanupPlan.Entry(target: c, keeper: a, digest: digest)
        #expect(PhotoCleanupPlan(scanID: UUID(), entries: [ab,
            .init(target: c, keeper: a, digest: Data(repeating: 2, count: 32))]) == nil)
        let plan = try #require(PhotoCleanupPlan(scanID: UUID(), entries: [ab, ac]))
        #expect(plan.byteCount == 8)
        let fake = RecordingPhotoRemoval(outcomes: [b.id: .processed, c.id: .unknown])
        let result = try await fake.remove(plan)
        #expect(result.processedBytes == 4)
        #expect(result.outcomes[c.id] == .unknown)
    }

    @Test("M1-12: uncertain revisions and restricted access cannot expose data")
    func uncertain() async throws {
        let asset = try file(first, revision: "")
        #expect(asset.protections.contains(.unverified))
        let index: any PhotoIndexStore = MemoryPhotoIndex()
        try await index.save(.verified(digest: Data(repeating: 1, count: 32), byteCount: 4), for: asset, algorithm: 1)
        #expect(try await index.lookup(asset, algorithm: 1) == nil)
        let source = FakePhotoSource(id: root, assets: [asset], originals: [:], access: .restricted)
        #expect(await source.requestAccess() == .restricted)
        #expect(await source.promptCount == 0)
        await #expect(throws: PhotoReadError.permissionDenied) {
            for try await _ in await source.assets() {}
        }
    }

    @Test("M1-13: incomplete digests, short reads and failed analyses never enter the index")
    func invalidEvidence() async throws {
        let asset = try file(first)
        let digest = Data(repeating: 1, count: 32)
        let store: any PhotoIndexStore = MemoryPhotoIndex()
        for analysis: PhotoAnalysis in [.verified(digest: Data(), byteCount: 4),
                                        .verified(digest: digest, byteCount: 3),
                                        .failed(.notLocal), .pending] {
            try await store.save(analysis, for: asset, algorithm: 1)
            #expect(try await store.lookup(asset, algorithm: 1) == nil)
            try await store.clear()
        }
        let valid = PhotoAnalysis.verified(digest: digest, byteCount: 4)
        try await store.save(valid, for: asset, algorithm: 1)
        #expect(try await store.lookup(file(first, roots: [nested]), algorithm: 1) == valid)
        try await store.invalidate(nested)
        #expect(try await store.lookup(asset, algorithm: 1) == nil)
    }

    @Test("M1-14: a library plan keeps its namespace, rejects incomplete outcomes and cannot overflow")
    func libraryPlan() throws {
        let digest = Data(repeating: 1, count: 32)
        let items = try ["a", "b", "c"].map { local in
            try #require(PhotoAsset(id: .library(library: "system", local: local), sources: [library],
                                    revision: "1", name: nil, byteCount: .max))
        }
        let entries = items.dropFirst().map { PhotoCleanupPlan.Entry(target: $0, keeper: items[0], digest: digest) }
        #expect(PhotoCleanupPlan(scanID: UUID(), entries: entries) == nil)
        let plan = try #require(PhotoCleanupPlan(scanID: UUID(), entries: [entries[0]]))
        #expect(plan.scope == .library("system"))
        #expect(PhotoCleanupResult(plan: plan, outcomes: [:]) == nil)
        #expect(PhotoCleanupResult(plan: plan, outcomes: [items[0].id: .processed]) == nil)
        #expect(PhotoCleanupResult(plan: plan, outcomes: [items[1].id: .processed])?.processedBytes == .max)
    }
}
