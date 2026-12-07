import Foundation
import AppKit

/// Where Zenith Command opens: centred on the screen the pointer is on, in its upper part (like Spotlight), so the
/// field sits where the eye already is and the list grows downwards.
public enum CommandPalettePlacement {
    /// The gap kept to the screen's sides when the screen is narrow.
    public static let sideMargin: CGFloat = 24

    /// Pure version: `visibleFrame` is the screen without the menu bar and the Dock. The panel's top edge rests about a
    /// fifth of the way down (never closer than 60 pt to the top), the panel narrows on a screen that is not wide
    /// enough, and it never leaves the visible frame (a short screen moves it up).
    public static func frame(visibleFrame: NSRect, size: CGSize) -> NSRect {
        let area = (visibleFrame.width > 0 && visibleFrame.height > 0)
            ? visibleFrame
            : NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let width = min(size.width, max(320, area.width - 2 * sideMargin))
        let height = min(size.height, area.height)
        let x = area.midX - width / 2
        let drop = max(60, area.height * 0.2)
        var top = area.maxY - drop
        if top - height < area.minY { top = area.minY + height }
        return NSRect(x: x, y: top - height, width: width, height: height)
    }

    /// The frame on the screen the pointer is on, else the main one.
    @MainActor
    public static func frame(mouseLocation: CGPoint, size: CGSize, screens: [NSScreen] = NSScreen.screens) -> NSRect {
        let screen = screens.first { NSMouseInRect(mouseLocation, $0.frame, false) } ?? NSScreen.main ?? screens.first
        return frame(visibleFrame: screen?.visibleFrame ?? .zero, size: size)
    }
}

/// The palette's second step for Keep Awake: asked "for how long?", it shows `KeepAwakeMode.quickChoices` in place of
/// the list. Never starts anything silently: a click that meant "until turned off" left people asking how long it
/// would hold (the island's dock has the same rule).
@MainActor
public final class CommandPaletteDurationChoice: ObservableObject {
    public let choices: [KeepAwakeMode]
    @Published public private(set) var isShowing = false
    @Published public private(set) var selectedIndex = 0

    public init(choices: [KeepAwakeMode] = KeepAwakeMode.quickChoices) {
        self.choices = choices
    }

    public var selected: KeepAwakeMode? {
        choices.indices.contains(selectedIndex) ? choices[selectedIndex] : nil
    }

    public func begin() {
        selectedIndex = 0
        isShowing = true
    }

    /// Back to the list.
    public func cancel() {
        isShowing = false
        selectedIndex = 0
    }

    /// Moves the selection and wraps around at both ends.
    public func move(by step: Int) {
        guard !choices.isEmpty else { return }
        selectedIndex = ((selectedIndex + step) % choices.count + choices.count) % choices.count
    }

    public func select(_ index: Int) {
        if choices.indices.contains(index) { selectedIndex = index }
    }
}
