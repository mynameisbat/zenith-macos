import Foundation
import Observation

/// The tools run most recently, newest first, for the palette's empty state. Never remembers Quit.
@MainActor
public final class CommandPaletteRecents {
    public static let defaultsKey = "zenith_command_palette_recents"
    public static let limit = 5

    private let defaults: UserDefaults?
    private var names: [String]

    /// `nil` defaults keeps the list in memory only (tests).
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
        self.names = defaults?.stringArray(forKey: Self.defaultsKey) ?? []
    }

    public var tools: [IslandTool] {
        var seen = Set<IslandTool>()
        return names.compactMap(IslandTool.init(rawValue:)).filter { $0 != .quit && $0 != .allTools && seen.insert($0).inserted }
    }

    public func record(_ tool: IslandTool) {
        guard tool != .quit, tool != .allTools else { return }
        names = Array(([tool.rawValue] + names.filter { $0 != tool.rawValue }).prefix(Self.limit))
        defaults?.set(names, forKey: Self.defaultsKey)
    }

    public func clear() {
        names = []
        defaults?.removeObject(forKey: Self.defaultsKey)
    }
}

/// Zenith Command's state: a query, the ranked results and a selection moved with the arrow keys (which wraps).
@MainActor
@Observable
public final class CommandPaletteModel {
    public static let maxSuggestions = 8

    public var query: String = "" {
        didSet { if query != oldValue { selectedIndex = 0 } }
    }
    public private(set) var selectedIndex: Int = 0

    private let catalog: [CommandPaletteItem]
    private let recents: CommandPaletteRecents
    private let isAvailable: (IslandTool) -> Bool

    public init(
        catalog: [CommandPaletteItem] = CommandPaletteCatalog.items,
        recents: CommandPaletteRecents,
        isAvailable: @escaping (IslandTool) -> Bool = { _ in true }
    ) {
        self.catalog = catalog
        self.recents = recents
        self.isAvailable = isAvailable
    }

    public var isShowingSuggestions: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Recently run tools first, then the defaults, each once, only what can run, at most eight.
    public var suggestions: [CommandPaletteItem] {
        access(keyPath: \.suggestions) // the recents are not observable: `noteRun` announces them
        var seen = Set<IslandTool>()
        var list: [CommandPaletteItem] = []
        for tool in recents.tools + CommandPaletteCatalog.defaultSuggestions where seen.insert(tool).inserted {
            if isAvailable(tool), let item = catalog.first(where: { $0.tool == tool }) { list.append(item) }
        }
        return Array(list.prefix(Self.maxSuggestions))
    }

    public var results: [CommandPaletteItem] {
        if isShowingSuggestions { return suggestions }
        return CommandPaletteSearch.rank(query, in: catalog.filter { isAvailable($0.tool) })
    }

    public var selected: CommandPaletteItem? {
        let list = results
        guard !list.isEmpty else { return nil }
        return list[min(max(selectedIndex, 0), list.count - 1)]
    }

    /// Moves the selection and wraps around at both ends.
    public func moveSelection(by step: Int) {
        let count = results.count
        guard count > 0 else { return }
        let current = min(max(selectedIndex, 0), count - 1)
        selectedIndex = ((current + step) % count + count) % count
    }

    public func select(_ item: CommandPaletteItem) {
        if let index = results.firstIndex(where: { $0.id == item.id }) { selectedIndex = index }
    }

    /// Back to the empty state, for the next time the palette opens.
    public func reset() {
        query = ""
        selectedIndex = 0
    }

    /// Remembers that `tool` was run, so it leads the empty state next time.
    public func noteRun(_ tool: IslandTool) {
        withMutation(keyPath: \.suggestions) { recents.record(tool) }
    }
}
