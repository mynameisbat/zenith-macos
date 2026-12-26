import Foundation
import CoreGraphics
import os

/// A full page the island grows into: one of Zenith's tools, drawn inside the island instead of in a window.
///
/// A page is opened from the dock or from the Tools page (`ZenithIslandState.openPage`) and stays open until it is closed: by its
/// close button, Escape or a click anywhere else. Leaving it with the pointer does not close it, because a page is
/// something to work in (lists to scroll, fields to type in, confirmations that appear elsewhere on screen).
///
/// There are three, and none is wider than the island (`ZenithIslandGeometry.expandedWidth`, 380 pt): the island is a
/// black bar over the menu bar, and a wider one would cover the status items beside the notch. Everything that needs
/// more room (Settings, the Cleaner, Ports, Homebrew) opens in Zenith's Settings window instead.
public enum IslandPage: String, CaseIterable, Sendable, Identifiable {
    /// What the machine is doing: running apps, CPU, memory, storage and network speed.
    case system
    /// Every tool, in groups (`IslandTool.groups`), and the dock's editor. Opened from "Edit Dock…" and from the All Tools
    /// button's context menu ("Show All Tools"); the dock's last button opens Zenith Command instead.
    case tools
    /// The brightness (and, over DDC, the volume) of every display.
    case displays

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return String(localized: "System")
        case .tools: return String(localized: "Tools")
        case .displays: return String(localized: "Displays")
        }
    }

    public var icon: String {
        switch self {
        case .system: return "cpu"
        case .tools: return "square.grid.2x2.fill"
        case .displays: return "sun.max.fill"
        }
    }

    /// The size the page's content wants, below the island's top strip, and never wider than the island. A small
    /// display gets less (`ZenithIslandGeometry.expandedSize`).
    public var contentSize: CGSize {
        switch self {
        case .system: return CGSize(width: ZenithIslandGeometry.expandedWidth, height: 476)
        // Four rows of tools, followed by the dock strip.
        case .tools: return CGSize(width: ZenithIslandGeometry.expandedWidth, height: 430)
        case .displays:
            return CGSize(width: ZenithIslandGeometry.expandedWidth, height: IslandDisplaysPageSizing.contentHeight(forDisplays: IslandDisplaysPageSizing.displayCount))
        }
    }
}

/// How tall the Displays page is: a card per display. The island's window is sized when a page opens, so the number of
/// displays is kept here (`DisplayBrightnessService` sets it each time it looks at the displays) and the page opens at
/// the right height. More than four scroll.
public enum IslandDisplaysPageSizing {
    private static let count = OSAllocatedUnfairLock(initialState: 0)

    public static var displayCount: Int {
        get { count.withLock { $0 } }
        set { count.withLock { $0 = max(newValue, 0) } }
    }

    /// A card is 64 pt with a brightness slider and 90 with a volume slider too: 88 each, 10 pt between and 14 pt
    /// around, so the usual one or two displays fit exactly and a crowded page scrolls. With no display there is one
    /// line of text.
    public static let cardHeight: CGFloat = 88
    public static let spacing: CGFloat = 10
    public static let padding: CGFloat = 14
    public static let maxVisibleCards = 4

    public static func contentHeight(forDisplays count: Int) -> CGFloat {
        let cards = min(max(count, 1), maxVisibleCards)
        guard count > 0 else { return 2 * padding + 64 }
        return 2 * padding + CGFloat(cards) * cardHeight + CGFloat(cards - 1) * spacing
    }
}

/// One of Zenith's tools as the island offers it: a button of the dock under the open island, and a labelled tile of
/// the Tools page (`IslandPage.tools`), where every tool is, in groups. The dock's last button (`.allTools`) is not a
/// tool of that kind: it opens Zenith Command, the search palette, which is the way to everything that is not on the dock.
///
/// A tool starts something and nothing more: it opens its page in the island (System, Displays), opens Zenith's
/// Settings window on the right tab (Cleaner, Ports, Homebrew, Uninstall, Settings), flips a switch (Privacy Shield,
/// Keep Awake), or runs the same code the Command Hub's button did, with the same confirmations. Nothing here runs in
/// the background.
public enum IslandTool: String, CaseIterable, Sendable, Identifiable {
    case area, screen, record, ocr
    case clipboard, cleaning, privacyShield, keepAwake
    case clean, uninstall, cleaner, boost
    case system, ports, homebrew, displays
    case cleanPhotos, settings, quit, allTools

    public var id: String { rawValue }

    /// A named group of the Tools page.
    public struct Group: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let tools: [IslandTool]
        public var tileWidth: CGFloat { (ZenithIslandGeometry.expandedWidth - 32) / CGFloat(max(4, tools.count)) }
    }

    /// Every tool that does something, by what it is for. Settings and Quit are not in a group: the Tools page
    /// keeps them apart, as two small buttons at the end of its dock strip, so nobody quits Zenith reaching for a tool.
    public static var groups: [Group] {
        [
            Group(id: "capture", title: String(localized: "Capture"), tools: [.area, .screen, .record, .ocr]),
            Group(id: "everyday", title: String(localized: "Everyday"), tools: [.clipboard, .cleaning, .privacyShield, .keepAwake]),
            Group(id: "cleanup", title: String(localized: "Clean Up"), tools: [.clean, .uninstall, .cleaner, .boost, .cleanPhotos]),
            Group(id: "system", title: String(localized: "System"), tools: [.system, .ports, .homebrew, .displays])
        ]
    }

    /// The Command Hub action this tool stands for, if it is one of them.
    public var hubAction: ZenithHubAction? {
        switch self {
        case .area: return .area
        case .screen: return .screen
        case .record: return .record
        case .ocr: return .ocr
        case .clipboard: return .clipboard
        case .cleaning: return .cleaning
        default: return nil
        }
    }

    /// The page this tool opens in the island, if it opens one.
    public var page: IslandPage? {
        switch self {
        case .system: return .system
        case .displays: return .displays
        default: return nil
        }
    }

    public var opensPhotoWindow: Bool { self == .cleanPhotos }

    /// Whether this tool opens Zenith's Settings window (on its own tab) instead of anything on the island. Those
    /// pages are too wide for the island.
    public var opensSettingsWindow: Bool {
        switch self {
        case .uninstall, .cleaner, .ports, .homebrew, .settings: return true
        default: return false
        }
    }

    /// The dock's last button: it opens Zenith Command (the search palette) instead of a page.
    public var opensCommandPalette: Bool { self == .allTools }

    /// A switch: it shows whether it is on, and a click flips it without closing the island.
    public var isToggle: Bool {
        self == .privacyShield || self == .keepAwake
    }

    /// The tool's name, in full ("Capture Area", not "Area"): it is all a new user has to go by.
    public var title: String {
        if let hubAction { return hubAction.title }
        switch self {
        case .privacyShield: return String(localized: "Privacy Shield")
        case .keepAwake: return String(localized: "Keep Awake")
        case .clean: return String(localized: "Quick Clean")
        case .uninstall: return String(localized: "Uninstall App")
        case .cleanPhotos: return String(localized: "Clean Photos")
        case .cleaner: return String(localized: "Cleaner")
        case .boost: return String(localized: "Boost")
        case .system: return String(localized: "System")
        case .ports: return String(localized: "Ports")
        case .homebrew: return String(localized: "Homebrew")
        case .displays: return String(localized: "Displays")
        case .settings: return String(localized: "Settings")
        case .quit: return String(localized: "Quit Zenith")
        default: return String(localized: "Search Tools")
        }
    }

    /// What the tool does, for its tooltip and VoiceOver.
    public var detail: String {
        if let hubAction { return hubAction.detail }
        switch self {
        case .privacyShield: return String(localized: "Look sites up over encrypted DNS through a local proxy")
        case .keepAwake: return String(localized: "Keep the Mac from going to sleep on its own")
        case .clean: return String(localized: "Scan for system junk; you confirm what to delete before anything goes")
        case .uninstall: return String(localized: "Pick an app and move it and its files to the Trash")
        case .cleanPhotos: return String(localized: "Find exact duplicates in Photos and folders")
        case .cleaner: return String(localized: "System junk, project build folders, old installers and leftovers")
        case .boost: return String(localized: "Free inactive memory and flush the DNS cache")
        case .system: return String(localized: "Running apps, CPU, memory, storage and network speed")
        case .ports: return String(localized: "Processes listening on network ports")
        case .homebrew: return String(localized: "Installed and outdated Homebrew packages")
        case .displays: return String(localized: "Brightness and volume of each display")
        case .settings: return String(localized: "Open Zenith's settings")
        case .quit: return String(localized: "Quit Zenith")
        default: return String(localized: "Find any tool by name")
        }
    }

    public var icon: String {
        if let hubAction { return hubAction.icon }
        switch self {
        case .privacyShield: return "lock.shield.fill"
        case .keepAwake: return "mug.fill"
        case .clean: return "sparkles"
        case .uninstall: return "trash.fill"
        case .cleanPhotos: return "photo.stack.fill"
        case .cleaner: return "externaldrive.fill"
        case .boost: return "bolt.fill"
        case .system: return IslandPage.system.icon
        case .ports: return "network"
        case .homebrew: return "shippingbox.fill"
        case .displays: return IslandPage.displays.icon
        case .settings: return "gearshape.fill"
        case .quit: return "power"
        default: return "magnifyingglass"
        }
    }

    /// The global shortcut that does the same, for the tooltip.
    public var hotKeyId: String? { self == .allTools ? HotKeyDefinition.commandPaletteId : hubAction?.hotKeyId }
}

/// Which tools are on the dock under the open island, and in what order. The user arranges it (the Tools page's
/// "Edit" and the dock's context menu); `IslandWidgetSettings.dockLayout` saves it.
///
/// The rules live here so every way of editing obeys them: at most `maxPinned` tools, each once, only tools that have
/// a tile on the Tools page (so never Quit, which must not sit one click from a capture button), and All Tools always
/// last and never removable, because it is the way to everything that is not on the dock.
public struct IslandDockLayout: Equatable, Sendable {
    public static let maxPinned = 6
    public static let defaultPinned: [IslandTool] = [.area, .clipboard, .clean, .uninstall, .privacyShield, .keepAwake]

    /// The tools the user chose, in order, without the fixed last button.
    public private(set) var pinned: [IslandTool]

    public init(pinned: [IslandTool] = IslandDockLayout.defaultPinned) {
        self.pinned = Self.sanitized(pinned)
    }

    /// From what was saved: `nil` (nothing saved yet) gives the default; names this version does not know are
    /// dropped; an empty list is a dock the user emptied on purpose.
    public init(storedIdentifiers: [String]?) {
        guard let storedIdentifiers else {
            self.init()
            return
        }
        self.init(pinned: storedIdentifiers.compactMap(IslandTool.init(rawValue:)))
    }

    public var storedIdentifiers: [String] { pinned.map(\.rawValue) }

    /// What the dock draws: the chosen tools, then All Tools.
    public var tools: [IslandTool] { pinned + [.allTools] }

    public var isFull: Bool { pinned.count >= Self.maxPinned }

    public func contains(_ tool: IslandTool) -> Bool { pinned.contains(tool) }

    /// A tool can go on the dock if it has a tile on the Tools page.
    public static func canPin(_ tool: IslandTool) -> Bool {
        IslandTool.groups.contains { $0.tools.contains(tool) }
    }

    private static func sanitized(_ tools: [IslandTool]) -> [IslandTool] {
        var seen = Set<IslandTool>()
        return Array(tools.filter { canPin($0) && seen.insert($0).inserted }.prefix(maxPinned))
    }

    /// Adds `tool` at the end. Returns false, changing nothing, if it cannot be pinned, is there already, or the
    /// dock is full.
    @discardableResult
    public mutating func pin(_ tool: IslandTool) -> Bool {
        guard Self.canPin(tool), !contains(tool), !isFull else { return false }
        pinned.append(tool)
        return true
    }

    public mutating func unpin(_ tool: IslandTool) {
        pinned.removeAll { $0 == tool }
    }

    /// Removes `tool` if it is on the dock, else adds it. Returns whether anything changed (adding to a full dock
    /// does not).
    @discardableResult
    public mutating func toggle(_ tool: IslandTool) -> Bool {
        if contains(tool) {
            unpin(tool)
            return true
        }
        return pin(tool)
    }

    /// Puts `tool` at `index` among the chosen tools (clamped to the ends).
    public mutating func move(_ tool: IslandTool, to index: Int) {
        guard let current = pinned.firstIndex(of: tool) else { return }
        let target = min(max(index, 0), pinned.count - 1)
        guard target != current else { return }
        pinned.remove(at: current)
        pinned.insert(tool, at: target)
    }

    public func canMove(_ tool: IslandTool, by offset: Int) -> Bool {
        guard let current = pinned.firstIndex(of: tool) else { return false }
        return pinned.indices.contains(current + offset) && offset != 0
    }

    /// One step left (-1) or right (+1).
    public mutating func move(_ tool: IslandTool, by offset: Int) {
        guard canMove(tool, by: offset), let current = pinned.firstIndex(of: tool) else { return }
        move(tool, to: current + offset)
    }

    /// Where an icon dragged sideways belongs: it started at `startIndex` and has been moved `translation` points;
    /// each slot is `slotWidth` wide. Half a slot is enough to change places.
    public static func dragTargetIndex(startIndex: Int, translation: CGFloat, slotWidth: CGFloat, count: Int) -> Int {
        guard count > 0, slotWidth > 0, translation.isFinite else { return startIndex }
        let steps = Int((translation / slotWidth).rounded())
        return min(max(startIndex + steps, 0), count - 1)
    }

    /// Where the dragged icon is drawn, from the leading edge of the row: under the pointer, and no further than
    /// `overshoot` points past either end.
    public static func dragGhostOffset(
        startIndex: Int, translation: CGFloat, slotWidth: CGFloat, count: Int, overshoot: CGFloat = 8
    ) -> CGFloat {
        guard count > 0, translation.isFinite else { return CGFloat(startIndex) * slotWidth }
        let limit = CGFloat(count - 1) * slotWidth
        return min(max(CGFloat(startIndex) * slotWidth + translation, -overshoot), limit + overshoot)
    }
}
