import Foundation
import Testing
@testable import ZenithCore
import ZenithTestSupport

@Suite("System Optimizer & Maintenance Service Suite")
struct SystemOptimizerServiceTests {
    /// A throwaway home with both Quick Look folders, each with one file of 4 KB in it.
    private struct Sandbox {
        let folder: URL
        let commands = RecordingCommandRunner()
        var home: URL { folder.appendingPathComponent("home") }
        var quickLook: URL { home.appendingPathComponent("Library/Caches/Quick Look") }
        var applesOwn: URL { home.appendingPathComponent("Library/Caches/com.apple.QuickLook.thumbnailcache") }
        private var listFile: URL { folder.appendingPathComponent("whitelist.json") }

        init() throws {
            folder = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("zenith-optimizer-\(UUID().uuidString)").resolvingSymlinksInPath()
            for cache in [quickLook, applesOwn] {
                try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
                try Data(repeating: 1, count: 4096).write(to: cache.appendingPathComponent("thumbnails.data"))
            }
        }

        /// - Parameter list: What the user's list of protected items says; `nil` when there is no list.
        func optimizer(list: String? = nil) throws -> SystemOptimizerService {
            if let list { try Data(list.utf8).write(to: listFile) }
            return SystemOptimizerService(
                homeDirectory: home.path, whitelist: CleanerWhitelistService(storageURL: listFile), runner: commands.runner)
        }

        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    @Test("OPT-01: Scan returns every optimization task once")
    func testScanReturnsAllCategories() {
        let tasks = SystemOptimizerService().scan()

        #expect(tasks.map(\.id) == OptimizationTaskId.allCases)
    }

    @Test("OPT-06: Refreshing Quick Look removes its cache folder, and leaves Apple's own to macOS")
    func testQuickLookCacheIsRemoved() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let optimizer = try sandbox.optimizer()

        let offered = optimizer.scanQuickLookCache(home: sandbox.home.path).reclaimableBytes
        #expect(offered >= 4096)
        #expect(try optimizer.execute(taskId: .quickLookCacheRefresh) == offered)

        #expect(!sandbox.exists(sandbox.quickLook))
        #expect(sandbox.exists(sandbox.applesOwn.appendingPathComponent("thumbnails.data")))
        #expect(sandbox.commands.didRun("qlmanage", containing: "cache"))
        #expect(optimizer.scanQuickLookCache(home: sandbox.home.path).reclaimableBytes == 0)
    }

    @Test("OPT-07: The user's list keeps the Quick Look cache, and so does a list that cannot be read", arguments: [true, false])
    func testQuickLookCacheIsProtected(readable: Bool) throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let optimizer = try sandbox.optimizer(list: readable ? #"{"paths": ["\#(sandbox.quickLook.path)"]}"# : "{ not json")

        #expect(optimizer.scanQuickLookCache(home: sandbox.home.path).reclaimableBytes == 0)
        #expect(try optimizer.execute(taskId: .quickLookCacheRefresh) == 0)
        #expect(sandbox.exists(sandbox.quickLook.appendingPathComponent("thumbnails.data")))
    }

    @Test("OPT-08: A Quick Look folder that is a link loses the link, not what it points to")
    func testQuickLookLinkIsNotFollowed() throws {
        let sandbox = try Sandbox()
        defer { sandbox.remove() }
        let elsewhere = sandbox.folder.appendingPathComponent("elsewhere")
        try FileManager.default.moveItem(at: sandbox.quickLook, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: sandbox.quickLook, withDestinationURL: elsewhere)

        #expect(try sandbox.optimizer().execute(taskId: .quickLookCacheRefresh) == 0)
        #expect(!sandbox.exists(sandbox.quickLook))
        #expect(sandbox.exists(elsewhere.appendingPathComponent("thumbnails.data")))
    }
}
