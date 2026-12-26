import Foundation

/// One entry of Zenith Command: a tool, with the words it can be found by.
public struct CommandPaletteItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let tool: IslandTool
    public let title: String
    public let detail: String
    public let icon: String
    public let groupTitle: String
    /// Search words that are not localized, so English always works whatever the UI language, plus Vietnamese ones
    /// written without accents (what most people type).
    public let keywords: [String]
    public let hotKeyId: String?

    public init(tool: IslandTool, groupTitle: String, keywords: [String]) {
        self.id = tool.rawValue
        self.tool = tool
        self.title = tool.title
        self.detail = tool.detail
        self.icon = tool.icon
        self.groupTitle = groupTitle
        self.keywords = keywords
        self.hotKeyId = tool.hotKeyId
    }
}

/// Every tool Zenith Command can run. `.allTools` is left out: the palette replaces it.
public enum CommandPaletteCatalog {
    public static var items: [CommandPaletteItem] {
        var list: [CommandPaletteItem] = []
        for group in IslandTool.groups {
            for tool in group.tools {
                list.append(CommandPaletteItem(tool: tool, groupTitle: group.title, keywords: keywords(for: tool)))
            }
        }
        let own = String(localized: "Zenith")
        list.append(CommandPaletteItem(tool: .settings, groupTitle: own, keywords: keywords(for: .settings)))
        list.append(CommandPaletteItem(tool: .quit, groupTitle: own, keywords: keywords(for: .quit)))
        return list
    }

    public static func item(for tool: IslandTool) -> CommandPaletteItem? {
        items.first { $0.tool == tool }
    }

    /// What the palette offers before anything is typed, after the recently used tools.
    public static let defaultSuggestions: [IslandTool] = [.area, .clipboard, .ocr, .clean, .privacyShield, .keepAwake, .system, .settings]

    static func keywords(for tool: IslandTool) -> [String] {
        switch tool {
        case .area: return ["capture", "screenshot", "snip", "region", "crop", "chup", "vung", "anh", "chup vung"]
        case .screen: return ["capture", "screenshot", "fullscreen", "full screen", "display", "chup", "man hinh", "toan man hinh"]
        case .record: return ["recording", "video", "screencast", "movie", "quay", "quay man hinh", "ghi hinh"]
        case .ocr: return ["text", "ocr", "qr", "barcode", "copy", "recognize", "chu", "doc", "doc chu", "van ban"]
        case .clipboard: return ["paste", "history", "copy", "clip", "dan", "lich su", "bo nho tam"]
        case .cleaning: return ["keyboard", "lock", "wipe", "trackpad", "lau", "ban phim", "khoa"]
        case .privacyShield: return ["dns", "doh", "proxy", "privacy", "block", "tracker", "vpn", "chan", "rieng tu", "bao mat"]
        case .keepAwake: return ["caffeine", "sleep", "awake", "amphetamine", "insomnia", "thuc", "ngu", "giu may thuc"]
        case .clean: return ["junk", "cache", "free space", "trash", "storage", "don", "rac", "don rac", "dung luong"]
        case .uninstall: return ["remove", "delete app", "app", "leftovers", "go", "go app", "xoa", "xoa app"]
        case .cleanPhotos: return ["clean photos", "duplicate photos", "don anh", "anh trung lap"]
        case .cleaner: return ["junk", "cache", "projects", "build", "installers", "leftovers", "dmg", "don dep", "rac"]
        case .boost: return ["memory", "ram", "speed", "faster", "flush dns", "optimize", "tang toc", "bo nho", "toi uu"]
        case .system: return ["cpu", "memory", "ram", "processes", "activity", "monitor", "network speed", "disk", "battery", "he thong", "tien trinh"]
        case .ports: return ["port", "listening", "network", "localhost", "server", "cong", "mang"]
        case .homebrew: return ["brew", "packages", "formulae", "cask", "update", "outdated", "goi"]
        case .displays: return ["brightness", "monitor", "screen", "ddc", "hidpi", "volume", "input", "man hinh", "do sang"]
        case .settings: return ["preferences", "options", "config", "shortcuts", "cai dat", "tuy chon", "phim tat"]
        case .quit: return ["exit", "thoat"]  // not "close"/"stop": "cl" or "st" must never offer Quit
        case .allTools: return ["tools", "all", "cong cu", "tat ca"]
        }
    }
}
