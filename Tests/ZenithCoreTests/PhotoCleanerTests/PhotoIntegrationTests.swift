import Foundation
import Testing
@testable import ZenithCore

private typealias Fixture = PhotoSamples
private let start = Date(timeIntervalSince1970: 1_700_000_000)

extension PhotoCleanerE2ETests {
    @Test("CP-TEST-303 CP-TEST-SAFE-01: a Shelf action scans only valid roots without prompting or writing")
    @MainActor func shelf() async throws {
        let tree = try PhotoTree()
        let file = try tree.write("album/a.png")
        try tree.write("album/b.png")
        try tree.write("Library.photoslibrary/inside.png")
        let alias = tree.root.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file.deletingLastPathComponent())
        let model = PhotoCleanerModel()
        model.navigate(.content)
        await model.scanDropped([file, alias, tree.root.appendingPathComponent("Library.photoslibrary")])
        #expect(model.sources.isEmpty && model.notice == .inaccessible && model.phase == .ready)
        await model.scanDropped([file.deletingLastPathComponent(),file.deletingLastPathComponent(),file])
        #expect(model.summary.count == 2 && model.exactCount == 1 && !model.hasContentScan)
        #expect(model.sources.count == 1 && model.notice == .inaccessible)
        #expect(model.page == .duplicates && model.policy.selected.isEmpty && model.approvalID == nil)
        let session = model.session
        model.smartSelect()
        model.review()
        await model.scanDropped([tree.root])
        #expect(model.session == session && model.layer == .review)
        #expect(try Data(contentsOf: file) == tree.png)
    }
}

extension PhotoScanCoordinatorTests {
    @Test("CP-TEST-304 CP-TEST-SAFE-15: off until enabled, no overlapping work, no consent prompts")
    @MainActor func scheduledGate() async throws {
        let client = LibraryDouble(block: "list")
        let source = PhotosLibrarySource(client: client, hasUsageDescription: true)
        let model = PhotoCleanerModel()
        model.replaceSources([source])
        #expect(model.automation.frequency == .off)
        #expect(await model.runScheduled(at: start) == 0)
        await model.configureSchedule(.daily, now: start)
        #expect(model.automation.next == start.addingTimeInterval(86400))
        #expect(await model.runScheduled(at: start.addingTimeInterval(86399)) == 0)
        let due = start.addingTimeInterval(86400)
        let run = Task { await model.runScheduled(at: due) }
        for _ in 0..<200 {
            if await client.waiting { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(await client.waiting)
        let token = model.session
        #expect(await model.runScheduled(at: due) == 0)
        await model.scan()
        await model.clearAnalysisCache()
        #expect(model.busy && model.session == token && model.activity != nil)
        model.cancel()
        #expect(await run.value == 0)
        #expect(model.phase == .cancelled && model.activity == nil && model.report == nil)
        let denied = FakePhotoSource(id: Fixture.photos, assets: [], originals: [:], access: .authorized)
        model.replaceSources([denied])
        await model.configureSchedule(.weekly, now: start)
        await denied.setAccess(.notDetermined)
        #expect(await model.runScheduled(at: start.addingTimeInterval(604800)) == 0)
        #expect(await denied.promptCount == 0)
        #expect(model.automation.frequency == .off && !model.hasLibrary)
        #expect(model.approvalID == nil && model.layer == .grid)
    }
}

extension PhotoCleanerModelTests {
    @Test("CP-TEST-305 CP-TEST-304: bookmarks survive restart, notify only verified increases, click is read-only")
    @MainActor func scheduledNotices() async throws {
        let key = "zenith.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let tree = try PhotoTree()
        try tree.write("a.png")
        let original = try tree.write("b.png")
        let first = PhotoCleanerModel(writes: nil, automation: .init(defaults: defaults))
        await first.addFolders([tree.root])
        await first.configureSchedule(.daily, now: start)
        #expect(first.automation.frequency == .daily)
        #expect(await first.runScheduled(at: start.addingTimeInterval(86400)) == 1)
        #expect(first.policy.selected.isEmpty && first.report == nil)
        first.close()
        let second = PhotoCleanerModel(writes: nil, automation: .init(defaults: defaults))
        await second.restoreSchedule()
        #expect(second.sources.count == 1 && second.automation.frequency == .daily)
        #expect(await second.runScheduled(at: start.addingTimeInterval(2*86400)) == 0)
        try tree.write("c.png")
        #expect(await second.runScheduled(at: start.addingTimeInterval(3*86400)) == 1)
        second.navigate(.overview)
        second.openScheduledResults()
        #expect(second.page == .duplicates && second.layer == .grid)
        #expect(second.exactCount == 1 && second.policy.selected.isEmpty && !second.canSubmit)
        #expect(await second.runScheduled(at: start.addingTimeInterval(3*86400)) == 0)
        #expect(try Data(contentsOf: original) == tree.png)
        await second.remove(try #require(second.sources.first?.id))
        let third = PhotoCleanerModel(writes: nil, automation: .init(defaults: defaults))
        await third.restoreSchedule()
        #expect(third.automation.frequency == .off && third.sources.isEmpty)
    }

    @Test("CP-TEST-305: partial scans never establish or replace notification evidence")
    @MainActor func partialSchedule() async throws {
        let a = try Fixture.item("a"), b = try Fixture.item("b")
        let bytes = Data([1,2,3])
        let source = try Fixture.source([a,b],[bytes,bytes])
        let model = PhotoCleanerModel()
        model.replaceSources([source])
        await model.configureSchedule(.daily, now: start)
        #expect(await model.runScheduled(at: start.addingTimeInterval(86400)) == 1)
        await source.disconnect()
        #expect(await model.runScheduled(at: start.addingTimeInterval(172800)) == 0)
        model.replaceSources([try Fixture.source([a,b],[bytes,bytes])])
        #expect(await model.runScheduled(at: start.addingTimeInterval(259200)) == 0)
        await model.configureSchedule(.off)
        #expect(model.automation.next == nil && model.automation.frequency == .off)
    }
}

extension PhotoIndexStoreTests {
    @Test("CP-TEST-307: report owned bytes, clear while idle, reopen cold, preserve exclusions and preferences")
    @MainActor func analysisStorage() async throws {
        let tree = try PhotoTree()
        let dir = tree.root.appendingPathComponent("Index")
        let excluded = try tree.write("album/protected/a.png")
        let original = try tree.write("album/a.png")
        try tree.write("album/b.png")
        let folder = try FolderPhotoSource(root: original.deletingLastPathComponent(), whitelist: tree.whitelist,
                                           excluding: [excluded.deletingLastPathComponent()])
        let coordinator = PhotoScanCoordinator.indexed(directory: dir)
        let signature = Data(repeating: 9, count: 32)
        try await coordinator.ignore(signature)
        let model = PhotoCleanerModel(writes: nil, coordinator: coordinator)
        model.replaceSources([folder])
        await model.scan()
        await model.scan()
        #expect(model.scanMetrics.cacheHits == 2)
        model.navigate(.settings)
        await model.refreshSettings()
        let bytes = try #require(model.cacheBytes)
        let size = try dir.appendingPathComponent("index.sqlite").resourceValues(forKeys: [.fileSizeKey]).fileSize
        #expect(bytes > 0 && bytes == Int64(size ?? -1))
        await model.clearAnalysisCache()
        #expect(model.summary.count == 0 && model.groups.isEmpty && model.sources.count == 1)
        let reopened = try SQLitePhotoIndex(directory: dir)
        let cold = try await Fixture.scan([folder], index: reopened)
        #expect(cold.duplicates.metrics.hashed == 2 && cold.assets.count == 2)
        #expect(try await SQLitePhotoIndex(directory: dir.appendingPathComponent("Reviews")).isIgnored(signature))
        #expect(try Data(contentsOf: original) == tree.png && Data(contentsOf: excluded) == tree.png)
    }
}

extension PhotoLibrarySourceTests {
    @Test("CP-TEST-308: revocation invalidates preview, source cache and schedule while unrelated sources survive")
    @MainActor func privacy() async throws {
        let tree = try PhotoTree()
        let store = try SQLitePhotoIndex(directory: tree.root)
        let model = PhotoCleanerModel(writes: nil, coordinator: .init(index: store))
        let a = try Fixture.item("a"), b = try Fixture.item("b")
        let c = try Fixture.item("c", source: Fixture.photos), d = try Fixture.item("d", source: Fixture.photos)
        let x = Data([1,2,3]), y = Data([4,5,6])
        let library = try Fixture.source([c,d],[y,y])
        model.replaceSources([try Fixture.source([a,b],[x,x]),library])
        await model.configureSchedule(.weekly, now: start)
        await model.scan()
        await model.refreshSettings()
        #expect(model.access[Fixture.photos] == .authorized)
        #expect(try await store.lookup(c, algorithm: 1) != nil)
        model.openPreview(c.id)
        let preview = model.imageTicket(for: c.id)
        await library.setAccess(.denied)
        await model.refreshAccess()
        #expect(!model.acceptsPreview(preview) && model.layer == .grid && model.asset(c.id) == nil)
        #expect(model.policy.selected.isEmpty && !model.hasLibrary && !model.canSubmit)
        #expect(!model.automation.includes(Fixture.photos) && model.automation.includes(Fixture.root))
        #expect(try await store.lookup(c, algorithm: 1) == nil)
        #expect(try await store.lookup(a, algorithm: 1) != nil)
        await model.remove(Fixture.root)
        #expect(try await store.lookup(a, algorithm: 1) == nil)
        #expect(model.automation.frequency == .off)
    }
}

extension PhotoLibrarySourceTests {
    @Test("CP-TEST-308 CP-TEST-304: folder status reflects unmount, no reads on a detached volume")
    @MainActor func detachedVolume() async throws {
        let tree = try PhotoTree()
        let original = try tree.write("album/sample.png")
        let root = original.deletingLastPathComponent()
        let model = PhotoCleanerModel()
        await model.addFolders([root])
        let id = try #require(model.sources.first?.id)
        await model.configureSchedule(.daily, now: start)
        let moved = tree.root.appendingPathComponent("offline")
        try FileManager.default.moveItem(at: root, to: moved)
        await model.refreshSettings()
        #expect(model.access[id] == .unavailable)
        #expect(await model.runScheduled(at: start.addingTimeInterval(86400)) == 0)
        #expect(model.summary.count == 0 && model.notice == .inaccessible)
        #expect(model.automation.includes(id))
        try FileManager.default.moveItem(at: moved, to: root)
        await model.refreshSettings()
        #expect(model.access[id] == .authorized)
        #expect(try Data(contentsOf: original) == tree.png)
    }
}

extension PhotoCleanerModelTests {
    @Test("CP-TEST-304 CP-TEST-SAFE-13: a damaged list of protected items stops every scan, says why and keeps the schedule")
    @MainActor func damagedList() async throws {
        let tree = try PhotoTree()
        let album = try tree.write("album/a.png").deletingLastPathComponent()
        try tree.write("album/b.png")
        let other = try tree.write("other/c.png").deletingLastPathComponent()
        let model = PhotoCleanerModel(writes: nil, whitelist: tree.whitelist)
        await model.addFolders([album])
        let id = try #require(model.sources.first?.id)
        await model.configureSchedule(.daily, now: start)
        await model.scan()
        model.smartSelect()
        #expect(model.exactCount == 1 && model.policy.selected.count == 1 && model.notice == nil)

        try tree.write("rules.json", Data(#"{"paths": ["#.utf8))
        let damaged = PhotoCleanerModel.Notice.protectedList(try #require(tree.whitelist.problem))
        await model.refreshAccess()    // coming back to the window: what was selected is protected now
        #expect(model.policy.selected.isEmpty && model.notice == damaged)
        await model.addFolders([other])
        #expect(model.sources.count == 1 && model.notice == damaged)
        await model.scan()
        #expect(model.summary.count == 0 && model.exactCount == 0 && model.notice == damaged)
        model.navigate(.overview)
        #expect(await model.runScheduled(at: start.addingTimeInterval(86400)) == 0)
        #expect(model.sources.map(\.id) == [id] && model.automation.includes(id) && model.notice == damaged)

        let dropped = PhotoCleanerModel(writes: nil, whitelist: tree.whitelist)
        await dropped.scanDropped([album])
        #expect(dropped.sources.isEmpty && dropped.notice == damaged)

        try tree.write("rules.json", Data("{}".utf8))
        #expect(await model.runScheduled(at: start.addingTimeInterval(86400)) == 1)
        #expect(model.exactCount == 1 && model.notice == nil)
    }

    @Test("CP-TEST-304 CP-TEST-305: source changes never silently opt in or emit old copies again")
    @MainActor func scheduleScope() async throws {
        let a = try Fixture.item("a"), b = try Fixture.item("b")
        let x = Data([1,2,3])
        let primary = try Fixture.source([a,b],[x,x])
        let second = try Fixture.source([Fixture.item("x", source: Fixture.usb)],[Data([9,8,7])])
        let model = PhotoCleanerModel()
        model.replaceSources([primary])
        await model.configureSchedule(.daily, now: start)
        #expect(await model.runScheduled(at: start.addingTimeInterval(86400)) == 1)
        model.replaceSources([primary,second])
        let due = start.addingTimeInterval(172800)
        #expect(await model.runScheduled(at: due) == 0)
        #expect(model.summary.count == 0 && !model.automation.includes(second.id))
        await model.configureSchedule(.daily, now: due)
        #expect(await model.runScheduled(at: due.addingTimeInterval(86400)) == 0)
        await model.remove(second.id)
        #expect(await model.runScheduled(at: due.addingTimeInterval(172800)) == 0)
        model.smartSelect()
        let session = model.session
        #expect(await model.runScheduled(at: due.addingTimeInterval(259200)) == 0)
        #expect(!model.policy.selected.isEmpty && model.session == session)
    }

    @Test("CP-TEST-304: a restricted library never requests access to enroll in the background")
    @MainActor func restrictedPlan() async {
        let source = FakePhotoSource(id: Fixture.photos, assets: [], originals: [:], access: .notDetermined)
        let model = PhotoCleanerModel()
        model.replaceSources([source])
        await model.configureSchedule(.daily)
        #expect(model.automation.frequency == .off && model.notice == .denied)
        #expect(await source.promptCount == 0)
    }
}

extension PhotoCleanerModelTests {
    @Test("CP-TEST-304 CP-TEST-305 R13-3: malformed schedules cannot enroll sources or seed invalid counts")
    @MainActor func invalidSchedule() throws {
        let domain = "zenith.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preference = "zenith.cleanPhotos.schedule.v1"
        let folder: [String: Any] = ["key": Fixture.root.storageKey, "library": false, "bookmark": Data([1])]
        let library: [String: Any] = ["key": Fixture.photos.storageKey, "library": true]
        func load(_ roots: [[String: Any]], counts: [String: Int] = [:]) throws -> PhotoFrequency {
            let values: [String: Any] = ["roots": roots, "frequency": "daily", "next": start, "counts": counts]
            defaults.set(try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0),
                         forKey: preference)
            return PhotoAutomation(defaults: defaults).frequency
        }
        #expect(try load([folder, library]) == .daily)
        #expect(try load([folder, folder]) == .off)
        #expect(try load([["key": Fixture.root.storageKey, "library": true]]) == .off)
        #expect(try load([["key": Fixture.root.storageKey, "library": false]]) == .off)
        #expect(try load([folder], counts: ["f." + Fixture.root.storageKey.base64EncodedString(): Int.min]) == .off)
    }
}
