import Foundation
import ImageIO
import Testing
@testable import ZenithCore

private typealias S = PhotoSamples

private func reviewSource(_ source: PhotoSourceID = S.root) throws -> FakePhotoSource {
    let items = try ["a", "b", "c"].map { try S.item($0, source: source) }
    return try S.source(items, Array(repeating: Data([1, 2, 3]), count: 3))
}

@Suite("Photo selection")
struct PhotoSelectionPolicyTests {
    @Test("CP-TEST-007: smart select only visible verified extras, preserve unrelated choices")
    func smart() async throws {
        let d = try S.item("d"), e = try S.item("e"), raw = try S.item("raw", locked: [.raw])
        let x = Data([4, 5, 6])
        let other = try S.source([d, e, raw], [x, x, x])
        let result = try await S.scan([other, reviewSource(S.photos)])
        var policy = PhotoSelectionPolicy(result)
        #expect(policy.selected.isEmpty)
        policy.smartSelect(visible: [d.id])
        #expect(policy.selected == [d.id])
        policy.smartSelect(visible: Set(result.assets.map(\.id)))
        #expect(policy.selected.count == 4)
        #expect(!policy.selected.contains(raw.id))
        policy.clear()
        #expect(policy.selected.isEmpty)
    }

    @Test("CP-TEST-008: keeping a selected item never selects the old keeper or the last copy")
    func keep() async throws {
        let result = try await S.scan([reviewSource()])
        let ids = result.assets.map(\.id)
        var policy = PhotoSelectionPolicy(result)
        for id in ids { policy.toggle(id) }
        #expect(policy.selected == Set(ids.dropFirst()))
        policy.keep(ids[1])
        #expect(policy.keeper(for: ids[0]) == ids[1])
        #expect(policy.selected == [ids[2]])
        policy.toggle(ids[1])
        #expect(policy.selected == [ids[2]])
    }

    @Test("CP-TEST-SAFE-03: reject similar, cross-source, insufficient evidence and protected targets")
    func exclusions() async throws {
        let file = try S.item("a"), library = try S.item("a", source: S.photos)
        let x = Data([1, 2, 3])
        let cross = try await S.scan([S.source([file], [x]), S.source([library], [x])])
        var result = try await S.scan([reviewSource()])
        let group = try #require(result.duplicates.groups.first)
        var control = PhotoSelectionPolicy(result)
        control.smartSelect(visible: Set(result.assets.map(\.id)))
        #expect(control.selected.count == 2)
        var similar = result
        similar.duplicates.groups = [try #require(PhotoGroup(members: group.members, keeper: group.keeper, kind: .similar))]
        result.duplicates.analyses[group.keeper] = nil
        let locked = try ["x", "y"].map { try S.item($0, locked: [.unverified]) }
        let unknown = try await S.scan([S.source(locked, [x, x])])
        for invalid in [cross, similar, result, unknown] {
            var policy = PhotoSelectionPolicy(invalid)
            policy.smartSelect(visible: Set(invalid.assets.map(\.id)))
            for item in invalid.assets { policy.toggle(item.id) }
            #expect(policy.selected.isEmpty)
        }
    }
}

@MainActor
@Suite("Photo review model", .serialized)
struct PhotoCleanerModelTests {
    @Test("CP-TEST-009: rotated JPEG, source metadata, preview focus and stale completions")
    func preview() async throws {
        let tree = try PhotoTree()
        let image = try #require(CGImageSourceCreateWithData(tree.png as CFData, nil))
        let original = try #require(CGImageSourceCreateImageAtIndex(image, 0, nil))
        let cropped = try #require(original.cropping(to: CGRect(x: 0, y: 0, width: 12, height: 6)))
        let data = NSMutableData()
        let dest = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cropped, [kCGImagePropertyOrientation: 6] as CFDictionary)
        try #require(CGImageDestinationFinalize(dest))
        try tree.write("雪.jpg", data as Data)
        try tree.write("copy.jpg", data as Data)
        let folder = try FolderPhotoSource(root: tree.root, whitelist: tree.whitelist)
        let model = PhotoCleanerModel()
        model.replaceSources([folder])
        await model.scan()
        let items = try #require(model.groups.first?.members)
        model.openPreview(items[0].id)
        let ticket = model.imageTicket(for: items[0].id)
        let preview = try await model.loadImage(items[0], size: 200)
        #expect(preview.height > preview.width)
        #expect(items[0].details.width == 6 && items[0].details.height == 12)
        #expect(items[0].details.path?.hasSuffix(".jpg") == true)
        #expect(items[0].details.format?.lowercased().contains("jpeg") == true)
        model.movePhoto(1)
        #expect(model.focus == items[1].id)
        #expect(!model.acceptsPreview(ticket))
        model.back()
        #expect(model.focus == items[1].id)
        #expect(model.layer == .grid)
        #expect(try S.item("unknown").details.width == nil)
    }

    @Test("CP-TEST-010: compare candidates, switch keeper and return to the same group")
    func compare() async throws {
        let model = PhotoCleanerModel()
        model.replaceSources([try reviewSource()])
        await model.scan()
        let members = try #require(model.groups.first?.members)
        model.compare(members[0].id)
        #expect(model.layer == .compare)
        #expect(model.focus == members[1].id)
        model.movePhoto(1)
        #expect(model.focus == members[2].id)
        model.keep(members[2].id)
        #expect(model.policy.keeper(for: members[1].id) == members[2].id)
        #expect(model.focus != members[2].id)
        model.back()
        #expect(model.layer == .grid)
        #expect(model.focus == members[0].id)
    }

    @Test("CP-TEST-011: shared bytes are counted separately from redundancy and unknown sizes")
    func totals() async throws {
        let bytes = Data(repeating: 5, count: 4_000_000)
        let a = try S.item("a", size: 4_000_000), b = try S.item("b", size: 4_000_000)
        let p = try S.item("p", source: S.photos, size: nil), missing = try S.item("m", source: S.photos, size: nil)
        let model = PhotoCleanerModel()
        model.replaceSources([try S.source([a,b],[bytes,bytes]), try S.source([p,missing],[bytes,nil])])
        await model.scan()
        #expect(model.summary.count == 4)
        #expect(model.summary.bytes == 12_000_000)
        #expect(model.summary.unknown == 1)
        #expect(model.summary.unverified == 1)
        #expect(model.policy.redundantBytes == 4_000_000)
        #expect(model.groups.count == 1)
        model.navigate(.comparison)
        model.smartSelect()
        model.toggle(b.id)
        #expect(model.policy.selected.isEmpty)
        #expect(model.comparison?.matches.count == 1)
    }

    @Test("CP-TEST-SAFE-02: empty initial selection, cancellation, rescan, source change and reopen")
    func reset() async throws {
        let model = PhotoCleanerModel()
        #expect(!model.canScan)
        model.replaceSources([try reviewSource()])
        await model.scan()
        #expect(model.policy.selected.isEmpty)
        model.smartSelect()
        #expect(model.policy.selected.count == 2)
        await model.scan()
        #expect(model.policy.selected.isEmpty)
        model.smartSelect()
        model.replaceSources([])
        #expect(model.policy.selected.isEmpty)
        #expect(model.discarded == 2)
        #expect(model.groups.isEmpty)
        #expect(PhotoCleanerModel().policy.selected.isEmpty)
    }

    @Test("CP-TEST-SAFE-02: changing a file during review locks the whole group and dismisses confirmation")
    func changedFile() async throws {
        let tree = try PhotoTree()
        let url = try tree.write("a.png")
        try tree.write("b.png")
        let model = PhotoCleanerModel()
        await model.addFolders([tree.root, tree.root])
        #expect(model.sources.count == 1)
        await model.scan()
        model.smartSelect()
        model.review()
        model.confirm(.files)
        let item = try #require(model.groups.first?.members.first { $0.name == "a.png" })
        try Data([0]).write(to: url, options: .atomic)
        await #expect(throws: (any Error).self) { try await model.loadImage(item, size: 128) }
        #expect(model.unavailable.contains(item.id))
        #expect(model.policy.selected.isEmpty)
        #expect(model.layer == .grid)
        model.smartSelect()
        #expect(model.sections.isEmpty)
    }

    @Test("CP-TEST-SAFE-02: a lost keeper invalidates a pending review on reactivation without requesting a preview")
    func reactivation() async throws {
        let model = PhotoCleanerModel()
        let files = try reviewSource()
        model.replaceSources([files])
        await model.scan()
        model.smartSelect()
        model.review()
        model.confirm(.files)
        await files.disconnect()
        await model.refreshAccess()
        #expect(model.notice == .changed)
        #expect(model.layer == .grid)
        #expect(model.sections.isEmpty)
        #expect(model.policy.selected.isEmpty)
        #expect(model.policy.eligibleCount == 0)
    }

    @Test("CP-TEST-SAFE-02: stop a pending scan and ignore completions after close")
    func stop() async throws {
        for closing in [false, true] {
            let client = LibraryDouble(block: "waiting")
            let model = PhotoCleanerModel()
            let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
            await model.addLibrary(source)
            let scanning = Task { await model.scan() }
            for _ in 0..<300 {
                if await client.waiting { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            try #require(await client.waiting)
            #expect(!model.canScan)
            if closing { model.close() }
            else { model.cancel(); #expect(model.phase == .stopping) }
            await scanning.value
            #expect(model.phase == (closing ? .ready : .cancelled))
            #expect(model.canScan == !closing)
            #expect(model.groups.isEmpty)
        }
    }

    @Test("CP-TEST-009: navigation and failed access must preserve existing folder results")
    func access() async throws {
        let tree = try PhotoTree()
        for file in try PhotoFixtures.f100().files.prefix(4) { try tree.write(file.name, file.data) }
        let model = PhotoCleanerModel()
        await model.addFolders([tree.root])
        await model.scan()
        #expect(model.groups.count == 2)
        model.moveGroup(1)
        #expect(model.focus == model.groups.last?.members.first?.id)
        let id = try #require(model.focus)
        model.compare(id)
        model.openPreview(try #require(model.focus))
        model.back()
        #expect(model.layer == .compare)
        model.back()
        #expect(model.focus == id)
        let library = try reviewSource(S.photos)
        await library.setAccess(.notDetermined)
        #expect(await library.promptCount == 0)
        await model.addLibrary(library)
        #expect(await library.promptCount == 1)
        #expect(model.notice == .denied)
        #expect(model.groups.count == 2)
        model.smartSelect()
        model.navigate(.overview)
        #expect(model.discarded == 2)
        #expect(model.policy.selected.isEmpty)
        await model.remove(try #require(model.sources.first?.id))
        #expect(!model.canScan)
    }

    @Test("CP-TEST-011: adding an existing folder preserves empty completed results")
    func emptyFolder() async throws {
        let tree = try PhotoTree()
        let model = PhotoCleanerModel()
        await model.addFolders([tree.root])
        await model.scan()
        #expect(model.phase == .finished)
        await model.addFolders([tree.root])
        #expect(model.phase == .finished)
        #expect(model.summary.count == 0)
    }

    @Test("CP-TEST-SAFE-02: revocation clears library selections and cached views")
    func revoke() async throws {
        let model = PhotoCleanerModel()
        let photos = try reviewSource(S.photos)
        model.replaceSources([photos])
        await model.scan()
        model.smartSelect()
        let item = try #require(model.groups.first?.members.first)
        model.openPreview(item.id)
        let ticket = model.imageTicket(for: item.id)
        await photos.setAccess(.denied)
        await model.refreshAccess()
        #expect(!model.acceptsPreview(ticket))
        #expect(model.groups.isEmpty)
        #expect(model.policy.selected.isEmpty)
        #expect(model.layer == .grid)
    }
}

@MainActor
@Suite("Clean Photos review and cleanup", .serialized)
struct PhotoCleanerE2ETests {
    @Test("CP-TEST-012: review by scope, cancel confirmation, deselect and invalidate old intent")
    func review() async throws {
        let model = PhotoCleanerModel()
        model.replaceSources([try reviewSource(), try reviewSource(S.photos)])
        await model.scan()
        model.review()
        #expect(model.layer == .grid)
        model.smartSelect()
        model.review()
        #expect(model.layer == .review)
        #expect(model.sections.count == 2)
        #expect(model.sections.map(\.bytes) == [6, 6])
        let first = try #require(model.sections.first)
        #expect(first.scope == .files)
        model.confirm(first.scope)
        #expect(model.layer == .confirmation(.files))
        model.back()
        #expect(model.layer == .review)
        #expect(model.policy.selected.count == 4)
        model.confirm(first.scope)
        let item = try #require(first.targets.first)
        model.toggle(item.id)
        #expect(model.layer == .review)
        #expect(model.sections.first?.bytes == 3)
        for file in first.targets where model.policy.selected.contains(file.id) { model.toggle(file.id) }
        #expect(model.sections.count == 1)
        #expect(model.sections.first?.scope == .library("library"))
        model.confirm(.files)
        #expect(model.layer == .review)
        model.confirm(.library("library"))
        #expect(model.layer == .confirmation(.library("library")))
        model.back()
        model.back()
        #expect(model.layer == .grid)
    }
}
