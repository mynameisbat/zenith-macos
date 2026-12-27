import AppKit
import ZenithCore

/// Specialized non-activating floating panel positioned at the top of the screen for Zenith Island.
public final class ZenithIslandPanel: NSPanel {
    /// Only while a page is open: its search fields and text fields need the keyboard. The panel is non-activating,
    /// so taking the keyboard does not bring Zenith in front of the app being used.
    public override var canBecomeKey: Bool { ZenithIslandState.shared.page != nil }
    public override var canBecomeMain: Bool { false }

    public override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        self.isFloatingPanel = true
        self.level = .mainMenu + 1
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isReleasedWhenClosed = false
        self.acceptsMouseMovedEvents = true
        self.ignoresMouseEvents = true
        self.animationBehavior = .none
        // The island is black whatever the system appearance is, and its pages show views written for windows:
        // dark, so their text and controls are drawn for a dark background.
        self.appearance = NSAppearance(named: .darkAqua)
    }
}
