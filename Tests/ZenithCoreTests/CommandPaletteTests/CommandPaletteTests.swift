import Testing
import Foundation
import Observation
import Synchronization
@testable import ZenithCore

@MainActor
@Suite struct CommandPaletteTests {
    private func model(available: @escaping (IslandTool) -> Bool = { _ in true }, recents: CommandPaletteRecents = CommandPaletteRecents(defaults: nil)) -> CommandPaletteModel {
        CommandPaletteModel(recents: recents, isAvailable: available)
    }

    @Test("CMD-01: the catalog has every tool but All Tools, once, in group order, Settings and Quit last")
    func catalog() {
        let items = CommandPaletteCatalog.items
        let tools = items.map(\.tool)
        #expect(!tools.contains(.allTools))
        #expect(Set(tools) == Set(IslandTool.allCases).subtracting([.allTools]))
        #expect(tools.count == Set(tools).count)
        #expect(tools.suffix(2) == [.settings, .quit])
        #expect(items.first?.tool == .area)
        #expect(items.allSatisfy { $0.id == $0.tool.rawValue && !$0.keywords.isEmpty })
    }

    @Test("CMD-02: folding drops case, accents and Vietnamese đ")
    func fold() {
        #expect(CommandPaletteSearch.fold("Đổi") == "doi")
        #expect(CommandPaletteSearch.fold("ĐÃ Chụp") == "da chup")
        #expect(CommandPaletteSearch.fold("Ｃafé") == "cafe")
    }

    @Test("CMD-03: an unaccented Vietnamese word finds a tool by keyword")
    func vietnamese() {
        #expect(CommandPaletteSearch.rank("chup", in: CommandPaletteCatalog.items).first?.tool == .area)
        #expect(CommandPaletteSearch.rank("cài đặt", in: CommandPaletteCatalog.items).first?.tool == .settings)
    }

    @Test("CMD-04: 'cap' ranks the capture tools first and 'port' ranks Ports first")
    func ranking() {
        let cap = CommandPaletteSearch.rank("cap", in: CommandPaletteCatalog.items).prefix(2).map(\.tool)
        #expect(cap == [.area, .screen])
        #expect(CommandPaletteSearch.rank("port", in: CommandPaletteCatalog.items).first?.tool == .ports)
        #expect(CommandPaletteSearch.rank("zzzzq", in: CommandPaletteCatalog.items).isEmpty)
    }

    @Test("CMD-05: Quit is never found by one letter or a fuzzy match, only by a real word start")
    func quitGuard() {
        let items = CommandPaletteCatalog.items
        #expect(CommandPaletteSearch.rank("q", in: items).first?.tool != .quit)
        #expect(!CommandPaletteSearch.rank("it", in: items).contains { $0.tool == .quit })
        // Typing toward Clipboard, Cleaner or Start must not offer Quit at all.
        #expect(!CommandPaletteSearch.rank("cl", in: items).contains { $0.tool == .quit })
        #expect(!CommandPaletteSearch.rank("st", in: items).contains { $0.tool == .quit })
        #expect(CommandPaletteSearch.rank("quit", in: items).first?.tool == .quit)
        #expect(CommandPaletteSearch.rank("thoat", in: items).first?.tool == .quit)
    }

    @Test("CMD-06: several words must all match")
    func multiWord() {
        let items = CommandPaletteCatalog.items
        let result = CommandPaletteSearch.rank("clean cache", in: items)
        #expect(result.first?.tool == .clean || result.first?.tool == .cleaner)
        #expect(!result.contains { $0.tool == .quit })
        #expect(CommandPaletteSearch.rank("capture banana", in: items).isEmpty)
        #expect(CommandPaletteSearch.rank("  ", in: items) == items)
    }

    @Test("CMD-07: an empty query shows recents first, then the defaults, at most eight")
    func suggestions() {
        let recents = CommandPaletteRecents(defaults: nil)
        let m = model(recents: recents)
        #expect(m.isShowingSuggestions)
        #expect(m.results.map(\.tool) == CommandPaletteCatalog.defaultSuggestions)
        m.noteRun(.ports)
        m.noteRun(.homebrew)
        let tools = m.results.map(\.tool)
        #expect(tools.prefix(2) == [.homebrew, .ports])
        #expect(tools.count == 8)
        #expect(tools.count == Set(tools).count)
        m.query = "disp"
        #expect(!m.isShowingSuggestions)
        #expect(m.results.first?.tool == .displays)
    }

    @Test("CMD-08: tools that cannot run are left out of suggestions and results")
    func availability() {
        let m = model(available: { $0 != .system && $0 != .displays })
        #expect(!m.results.contains { $0.tool == .system })
        m.query = "display"
        #expect(!m.results.contains { $0.tool == .displays })
    }

    @Test("CMD-09: the selection wraps at both ends and a new query resets it")
    func selection() {
        let m = model()
        let count = m.results.count
        #expect(count > 2)
        m.moveSelection(by: -1)
        #expect(m.selectedIndex == count - 1)
        m.moveSelection(by: 1)
        #expect(m.selectedIndex == 0)
        m.moveSelection(by: 2)
        #expect(m.selected == m.results[2])
        m.query = "c"
        #expect(m.selectedIndex == 0)
        m.moveSelection(by: 1)
        m.select(m.results[0])
        #expect(m.selectedIndex == 0)
        m.moveSelection(by: 1)
        m.reset()
        #expect(m.query.isEmpty && m.selectedIndex == 0)
        let none = model(available: { _ in false })
        none.moveSelection(by: 1)
        #expect(none.selected == nil)
    }

    @Test("CMD-10: recents dedupe, keep five, never hold Quit, and persist")
    func recents() throws {
        let name = "CMD-10-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let r = CommandPaletteRecents(defaults: defaults)
        for tool in [IslandTool.area, .ocr, .clean, .ports, .boost, .area, .quit, .homebrew] { r.record(tool) }
        #expect(r.tools == [.homebrew, .area, .boost, .ports, .clean])
        #expect(CommandPaletteRecents(defaults: defaults).tools == r.tools)
        defaults.set(["nonsense", "ports"], forKey: CommandPaletteRecents.defaultsKey)
        #expect(CommandPaletteRecents(defaults: defaults).tools == [.ports])
        r.clear()
        #expect(r.tools.isEmpty && CommandPaletteRecents(defaults: defaults).tools.isEmpty)
    }

    @Test("CMD-12: running a tool announces that the suggestions changed")
    func noteRunAnnounces() {
        let subject = model()
        let announced = Mutex(false)
        withObservationTracking { _ = subject.results } onChange: { announced.withLock { $0 = true } }
        subject.noteRun(.ports)
        #expect(announced.withLock { $0 })
        #expect(subject.results.first?.tool == .ports)
    }

    @Test("CMD-11: the palette shortcut is ⌃⌥C, built in, and clashes with nothing")
    func hotKey() {
        let key = HotKeyDefinition.defaultCommandPalette
        #expect(HotKeyDefinition.builtIn(for: HotKeyDefinition.commandPaletteId) == key)
        #expect(key.menuStyleKeyEquivalent == "⌃⌥C")
        #expect(!key.clashesWithMacOSScreenshot)
        let others: [HotKeyDefinition] = [.defaultClipboard, .defaultAreaCapture, .defaultFullscreenCapture, .defaultOCR, .defaultCleaningMode, .defaultSnippetsMenu, .defaultRecordScreen, .defaultScrollingCapture, .defaultPinArea]
        #expect(!others.contains { $0.keyCode == key.keyCode && $0.carbonModifiers == key.carbonModifiers })
    }
}
