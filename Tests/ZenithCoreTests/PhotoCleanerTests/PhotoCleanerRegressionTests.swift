import Foundation
import Testing
@testable import ZenithCore

@Suite("Clean Photos platform requirements")
struct PhotoCleanerRegressionTests {
    @Test("CP-TEST-NFR-08: the shipping bundle requires macOS 27 and the updater rejects older systems")
    func minimumSystem() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("scripts/bundle_app.sh"), encoding: .utf8)
        let start = try #require(script.range(of: "<?xml"))
        let end = try #require(script.range(of: "</plist>"))
        let plist = Data(script[start.lowerBound..<end.upperBound].utf8)
        let info = try #require(PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
        let minimum = try #require(info["LSMinimumSystemVersion"] as? String)
        #expect(minimum == "27.0")
        let version = try #require(AppVersion(minimum))
        #expect(MinimumSystemMarker.line(for: version) == "Minimum macOS: 27.0")
        #expect(try #require(AppVersion("26.9")) < version)
        #expect(try #require(AppVersion("27.0")) >= version)
    }
}

extension PhotoCleanerRegressionTests {
    @Test("CP-TEST-301: one palette entry, localized search and both launch points share the controller")
    func launch() throws {
        let items = CommandPaletteCatalog.items
        #expect(items.filter { $0.id == "cleanPhotos" }.count == 1)
        for query in ["Clean Photos", "dọn ảnh", "don anh"] {
            #expect(CommandPaletteSearch.rank(query, in: items).first?.id == "cleanPhotos")
        }
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/ZenithApp")
        let cleaner = try String(contentsOf: app.appendingPathComponent("Views/Settings/CleanerSettingsTab.swift"), encoding: .utf8)
        let actions = try String(contentsOf: app.appendingPathComponent("Controllers/ZenithToolActions.swift"), encoding: .utf8)
        #expect(cleaner.contains("ZenithToolActions.run(.cleanPhotos)"))
        #expect(actions.contains("case .cleanPhotos: PhotoCleanerWindowController.shared.show()"))
    }
}

extension PhotoCleanerRegressionTests {
    @MainActor @Test("CP-TEST-SAFE-15: System Cleaner and Quick Clean cannot offer user pictures")
    func isolated() async throws {
        let tree = try PhotoTree()
        let photos = try tree.write("Pictures/test.png")
        try tree.write("Pictures/copy.png")
        try tree.write("Library/Caches/Homebrew/test.tmp")
        let cleaner = SystemCleanerService(homeDirectory: tree.root.path)
        await cleaner.scan()
        let paths = cleaner.categories.flatMap { $0.items.map(\.path) }
        #expect(!paths.contains { photos.path.hasPrefix($0) })
        // The test home is inside the system temp container. Check the production path rule separately.
        let home = "/Users/zenith-fixture-" + UUID().uuidString
        #expect(!SystemCleanerService.isPathSafeForDeletion(home + "/Pictures/test.png", home: home))
        #expect(try Data(contentsOf: photos) == tree.png)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let actions = try String(contentsOf: root.appendingPathComponent("Sources/ZenithApp/Controllers/ZenithToolActions.swift"), encoding: .utf8)
        #expect(actions.contains("case .clean: clean()"))
        #expect(!actions.contains("PhotoWriteAdapters") && !actions.contains(".approve("))
        let ui = try String(contentsOf: root.appendingPathComponent("Sources/ZenithApp/Views/PhotoCleaner/PhotoInspector.swift"), encoding: .utf8)
        #expect(ui.contains("model.approve("))
        #expect(!ui.contains("keyboardShortcut(.defaultAction)"))
    }
}

extension PhotoCleanerRegressionTests {
    @Test("CP-TEST-302: Island exposes one entry, palette still has one entry")
    func islandLaunch() {
        #expect(IslandTool.groups.flatMap(\.tools).filter { $0.rawValue == "cleanPhotos" }.count == 1)
        #expect(CommandPaletteCatalog.items.filter { $0.id == "cleanPhotos" }.count == 1)
    }
}

extension PhotoCleanerRegressionTests {
    @MainActor @Test("CP-TEST-306: window scope protects text entry, sheets, inactive windows and busy work")
    func shortcuts() {
        #expect(PhotoShortcutScope.accepts(key: true, editing: false, modal: false, busy: false))
        for mask in 1...15 {
            #expect(!PhotoShortcutScope.accepts(key: mask & 1 == 0, editing: mask & 2 != 0,
                                               modal: mask & 4 != 0, busy: mask & 8 != 0))
        }
    }

    @Test("CP-TEST-302 CP-TEST-303: Island progress and Shelf route to the shared controller")
    func islandBindings() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/ZenithApp")
        func source(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }
        #expect(try source("Views/Island/IslandToolsPanel.swift").contains("PhotoIslandProgress"))
        #expect(try source("Views/Island/ZenithDynamicIslandView.swift").contains("PhotoShelfTarget"))
        #expect(try source("Controllers/ZenithIslandWindowController.swift").contains("PhotoCleanerWindowController.shared.drop"))
        #expect(try source("AppDelegate.swift").contains("PhotoCleanerWindowController.shared.startScheduling()"))
    }
}
