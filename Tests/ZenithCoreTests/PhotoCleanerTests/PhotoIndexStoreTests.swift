import Foundation
import SQLite3
import Testing
@testable import ZenithCore

@Suite("Local duplicate index", .serialized)
struct PhotoIndexStoreTests {
    private typealias S = PhotoSamples
    private let evidence = PhotoAnalysis.verified(digest: Data(repeating: 7, count: 32), byteCount: 3)

    private func sql(_ directory: URL, _ statement: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open(directory.appendingPathComponent("index.sqlite").path, &db) == SQLITE_OK)
        try #require(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK)
    }

    @Test("CP-TEST-308: a new Photos session cannot reuse old identities but can revoke earlier results")
    func librarySessions() async throws {
        let tree = try PhotoTree()
        let old = try S.item("same", source: .library("first"))
        let new = try S.item("same", source: .library("second"))
        let folder = try S.item("same")
        let index = try SQLitePhotoIndex(directory: tree.root)
        try await index.save(evidence, for: old, algorithm: 1)
        try await index.save(evidence, for: folder, algorithm: 1)
        let reopened = try SQLitePhotoIndex(directory: tree.root)
        #expect(try await reopened.lookup(new, algorithm: 1) == nil)
        try await reopened.invalidate(.library("second"))
        #expect(try await reopened.lookup(old, algorithm: 1) == nil)
        #expect(try await reopened.lookup(folder, algorithm: 1) == evidence)
    }

    @Test("CP-TEST-308 CP-TEST-307: discard unscoped v1 cache once, preserve review choices")
    func migrateSourceKeys() async throws {
        let tree = try PhotoTree()
        let item = try S.item("a")
        let index = try SQLitePhotoIndex(directory: tree.root)
        let ignored = Data(repeating: 2, count: 32)
        try await index.ignore(ignored)
        try await index.save(evidence, for: item, algorithm: 1)
        try sql(tree.root, "PRAGMA user_version=1")
        let upgraded = try SQLitePhotoIndex(directory: tree.root)
        #expect(try await upgraded.lookup(item, algorithm: 1) == nil)
        #expect(try await upgraded.isIgnored(ignored))
        try await upgraded.save(evidence, for: item, algorithm: 1)
        let again = try SQLitePhotoIndex(directory: tree.root)
        #expect(try await again.lookup(item, algorithm: 1) == evidence)
    }

    @Test("CP-TEST-015: cold, reopen, change one original and version the algorithm")
    func incremental() async throws {
        let tree = try PhotoTree()
        let dir = tree.root.appendingPathComponent("cache")
        let a = try S.item("private-ID"), b = try S.item("b")
        let x = Data([1,2,3])
        let source = try S.source([a,b],[x,x])
        let cold = try await S.scan([source], index: SQLitePhotoIndex(directory: dir))
        #expect(cold.duplicates.metrics.hashed == 2)
        let index = try SQLitePhotoIndex(directory: dir)
        let warm = try await S.scan([source], index: index)
        #expect(warm.duplicates.metrics.hashed == 0)
        #expect(warm.duplicates.metrics.cacheHits == 2)
        #expect(warm.duplicates.metrics.comparisons == 1)
        #expect(warm.duplicates.groups.first?.id == cold.duplicates.groups.first?.id)
        let newB = try S.item("b", revision: "changed")
        let changed = try S.source([a,newB],[x,Data([3,2,1])])
        let next = try await S.scan([changed], index: index)
        #expect(next.duplicates.metrics.hashed == 1)
        #expect(next.duplicates.groups.isEmpty)
        let bumped = try await S.scan([changed], index: index, detector: .init(algorithm: 2))
        #expect(bumped.duplicates.metrics.hashed == 2)
        let db = try Data(contentsOf: dir.appendingPathComponent("index.sqlite"))
        for raw in ["private-ID","private-root","changed"] {
            #expect(db.range(of: Data(raw.utf8)) == nil)
        }
        let sentinel = try tree.write("cache/other.txt")
        try await index.clear()
        #expect(try await index.lookup(a, algorithm: 2) == nil)
        #expect(try Data(contentsOf: sentinel) == tree.png)
    }

    @Test("CP-TEST-015: a still-visible singleton retains its hash when its peer goes away")
    func survivingSingleton() async throws {
        let tree = try PhotoTree()
        let index = try SQLitePhotoIndex(directory: tree.root)
        let a = try S.item("a"), b = try S.item("b")
        let data = Data([1,2,3])
        let pair = try S.source([a,b],[data,data])
        _ = try await S.scan([pair], index: index)
        let single = try await S.scan([S.source([a],[data])], index: index)
        #expect(single.duplicates.metrics.hashed == 0)
        #expect(try await index.lookup(a, algorithm: 1) != nil)
        #expect(try await index.lookup(b, algorithm: 1) == nil)
        let again = try await S.scan([pair], index: index)
        #expect(again.duplicates.metrics.hashed == 1)
        #expect(again.duplicates.metrics.cacheHits == 1)
    }

    @Test("CP-TEST-015: a failed batch surfaces a warning while verified groups survive")
    func writeFailure() async throws {
        let tree = try PhotoTree()
        let coordinator = PhotoScanCoordinator.indexed(directory: tree.root)
        try sql(tree.root, "CREATE TRIGGER abort_write BEFORE INSERT ON records BEGIN SELECT RAISE(ABORT, 'full'); END;")
        let data = Data([1,2,3])
        let source = try S.source([S.item("a"),S.item("b")],[data,data])
        let scan = try await coordinator.start(sources: [source]).result.value
        #expect(scan.phase == .completed)
        #expect(scan.duplicates.groups.count == 1)
        #expect(scan.duplicates.cacheFailed)
    }

    @Test("CP-TEST-015: a forged cache match cannot bypass comparison")
    func forged() async throws {
        let tree = try PhotoTree()
        let index = try SQLitePhotoIndex(directory: tree.root)
        let a = try S.item("a"), b = try S.item("b")
        for item in [a,b] { try await index.save(evidence, for: item, algorithm: 1) }
        let scan = try await S.scan([S.source([a,b],[Data([1,2,3]),Data([1,2,4])])], index: index)
        #expect(scan.duplicates.metrics.cacheHits == 2)
        #expect(scan.duplicates.metrics.comparisons == 1)
        #expect(scan.duplicates.groups.isEmpty)
        let protected = try S.item("a", locked: [.unverified])
        #expect(try await index.lookup(protected, algorithm: 1) == nil)
    }

    @Test("CP-TEST-015: errors and cancellation roll back, only complete scans prune")
    func transaction() async throws {
        let tree = try PhotoTree()
        let index = try SQLitePhotoIndex(directory: tree.root)
        let a = try S.item("a"), b = try S.item("b")
        let entries = [a,b].map { PhotoIndexEntry(asset: $0, analysis: evidence) }
        try sql(tree.root, """
            CREATE TRIGGER abort_batch BEFORE INSERT ON records WHEN (SELECT COUNT(*) FROM records)>0
            BEGIN SELECT RAISE(ABORT, 'interrupted'); END;
            """)
        await #expect(throws: (any Error).self) {
            try await index.commit(entries, algorithm: 1, completed: [S.root])
        }
        #expect(try await index.lookup(a, algorithm: 1) == nil)
        try sql(tree.root, "DROP TRIGGER abort_batch")
        try await index.commit(entries, algorithm: 1, completed: [S.root])
        try await index.commit([], algorithm: 1, completed: [])
        #expect(try await index.lookup(b, algorithm: 1) == evidence)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await index.commit([], algorithm: 1, completed: [S.root])
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(try await index.lookup(a, algorithm: 1) == evidence)
        try await index.commit([entries[0]], algorithm: 1, completed: [S.root])
        #expect(try await index.lookup(b, algorithm: 1) == nil)
        #expect(try await index.lookup(a, algorithm: 1) == evidence)
    }

    @Test("CP-TEST-015: unavailable originals, lost permission and switched volumes")
    func access() async throws {
        let tree = try PhotoTree()
        let index = try SQLitePhotoIndex(directory: tree.root)
        let p = try S.item("p", source: S.photos)
        let photos = try S.source([p],[nil])
        try await index.save(evidence, for: p, algorithm: 1)
        let missing = try await S.scan([photos], index: index)
        #expect(missing.unverified == [p.id])
        await photos.setAccess(.denied)
        let denied = try await S.scan([photos], index: index)
        #expect(denied.assets.isEmpty)
        #expect(try await index.lookup(p, algorithm: 1) == nil)
        let file = try S.item("a")
        try await index.save(evidence, for: file, algorithm: 1)
        let moved = try S.item("a", source: S.usb)
        #expect(try await index.lookup(moved, algorithm: 1) == nil)
    }

    @Test("CP-TEST-015: protect linked files and fall back without losing matches")
    func linkedCache() async throws {
        let tree = try PhotoTree()
        let other = try tree.write("other")
        let link = tree.root.appendingPathComponent("index.sqlite")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        let coordinator = PhotoScanCoordinator.indexed(directory: tree.root)
        let source = try S.source([S.item("a"),S.item("b")],[tree.png,tree.png].map { Data($0.prefix(3)) })
        let result = try await coordinator.start(sources: [source]).result.value
        #expect(result.duplicates.cacheFailed)
        #expect(result.duplicates.groups.count == 1)
        #expect(try Data(contentsOf: other) == tree.png)
    }

    @Test("CP-TEST-015: failed invalidation disables access, partial scans keep disconnected records")
    func invalidation() async throws {
        let tree = try PhotoTree()
        let index = try SQLitePhotoIndex(directory: tree.root)
        let file = try S.item("x"), p = try S.item("p", source: S.photos)
        try await index.save(evidence, for: file, algorithm: 1)
        try await index.save(evidence, for: p, algorithm: 1)
        let disconnected = try S.source([file],[nil])
        await disconnected.disconnect()
        _ = try await S.scan([disconnected], index: index)
        #expect(try await index.lookup(file, algorithm: 1) == evidence)
        try sql(tree.root, "CREATE TRIGGER protect BEFORE DELETE ON records BEGIN SELECT RAISE(ABORT, 'busy'); END;")
        let revoked = try S.source([p],[nil])
        await revoked.setAccess(.denied)
        let result = try await S.scan([revoked], index: index)
        #expect(result.duplicates.cacheFailed)
        #expect(result.assets.isEmpty)
        await #expect(throws: (any Error).self) { try await index.lookup(p, algorithm: 1) }
    }

    @Test("CP-TEST-015: isolate bad databases before rebuilding", arguments: [true,false])
    func badSchema(corrupt: Bool) async throws {
        let tree = try PhotoTree()
        if corrupt { try tree.write("index.sqlite", Data(repeating: 42, count: 512)) }
        else { try sql(tree.root, "PRAGMA user_version=99") }
        #expect(throws: (any Error).self) { try SQLitePhotoIndex(directory: tree.root) }
        #expect(!FileManager.default.fileExists(atPath: tree.root.appendingPathComponent("index.sqlite").path))
        let index = try SQLitePhotoIndex(directory: tree.root)
        let asset = try S.item("new")
        try await index.save(evidence, for: asset, algorithm: 1)
        #expect(try await index.lookup(asset, algorithm: 1) == evidence)
    }
}
