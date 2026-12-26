import Foundation
import Testing
@testable import ZenithCore

@Suite("Clean Photos scan lifecycle")
struct PhotoScanCoordinatorTests {
    @Test("CP-TEST-014: cancel listing, midstream and pending callback, then restart", arguments: ["list", "chunk", "waiting"])
    func cancel(_ mode: String) async throws {
        let coordinator = PhotoScanCoordinator()
        let client = LibraryDouble(block: mode)
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        let run = try await coordinator.start(sources: [source])
        for _ in 0..<200 {
            if await client.waiting { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(await client.waiting)
        await #expect(throws: PhotoScanError.busy) { try await coordinator.start(sources: [source]) }
        await coordinator.cancel(run.id)
        let result = await run.result.value
        #expect(result.assets.isEmpty)
        #expect(result.phase == .cancelled)
        var terminal = 0
        for await event in run.progress {
            #expect(event.scanID == run.id)
            if [.cancelled, .completed, .failed].contains(event.phase) { terminal += 1 }
        }
        #expect(terminal == 1)
        let next = try await coordinator.start(sources: [PhotosLibrarySource(client: LibraryDouble(), hasUsageDescription: true)])
        await client.late()
        await coordinator.cancel(run.id)
        let newResult = await next.result.value
        #expect(next.id != run.id)
        #expect(newResult.phase == .completed)
        #expect(newResult.assets.count == 3)
        if mode != "list" { #expect(await client.cancelled) }
    }

    @Test("CP-TEST-014: progress and result agree, no duplicate terminal event")
    func progress() async throws {
        let tree = try PhotoTree()
        for file in try PhotoFixtures.f100().files { try tree.write(file.name, file.data) }
        let source = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let coordinator = PhotoScanCoordinator()
        let run = try await coordinator.start(sources: [source])
        var events: [PhotoScanProgress] = []
        for await event in run.progress { events.append(event) }
        let result = await run.result.value
        #expect(events.first?.phase == .listing)
        #expect(events.last?.processed == 100)
        #expect(events.last?.total == 100)
        #expect(events.filter { $0.phase == .completed }.count == 1)
        #expect(result.assets.count == 100)
        #expect(result.summary.errors == 0)
    }
}

@Suite("Clean Photos safety and private diagnostics", .serialized)
struct PhotoSafetyTests {
    @Test("CP-TEST-SAFE-17: public diagnostics contain only counts, even for provider errors")
    func redaction() async throws {
        let tree = try PhotoTree()
        try tree.write("private-ocr-path-ID/private-ocr-path-ID.png")
        let bad = PhotosLibrarySource(client: LibraryDouble(block: "error"), hasUsageDescription: true)
        let folder = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let result = try await scanPhotos([folder, bad])
        #expect(result.failures[bad.id] == .unavailable)
        #expect(result.summary.errors == 1)
        let data = try JSONEncoder().encode(result.summary)
        let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Int])
        #expect(Set(fields.keys) == ["processed", "errors", "skipped", "unverified"])
        #expect(fields["processed"] == 1)
        #expect(!String(decoding: data, as: UTF8.self).contains("private-ocr-path-ID"))
    }
}

extension PhotoScanCoordinatorTests {
    @Test("CP-TEST-003: reject empty scans and inconsistent revisions across two roots")
    func changedRevision() async throws {
        let coordinator = PhotoScanCoordinator()
        await #expect(throws: PhotoScanError.noSources) { try await coordinator.start(sources: []) }
        let id = PhotoAsset.ID.file(volume: "a", resource: "same")
        let sources = try ["parent", "child"].map { name in
            let root = PhotoSourceID.folder(volume: "a", root: name)
            let item = try #require(PhotoAsset(id: id, sources: [root], revision: name, name: "image.png"))
            return FakePhotoSource(id: root, assets: [item], originals: [:], access: .authorized)
        }
        let result = try await coordinator.start(sources: sources).result.value
        #expect(result.unverified == [id])
        #expect(result.summary.errors == 1)
        #expect(result.assets.count == 1)
    }
}
