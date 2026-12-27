import AppKit
import Foundation

/// Hardware-aware geometry calculation for Zenith Dynamic Island.
public struct ZenithIslandGeometry: Sendable, Equatable {
    public let hasNotch: Bool
    public let notchRect: CGRect
    public let idleWidth: CGFloat
    public let idleHeight: CGFloat
    /// The open island's width, and the height of what is going on in it: the strip of tabs (beside a notch the
    /// notch's own row) and the card under it. The dock is `dockHeight` more. The island is never wider than this,
    /// pages included: it is a black bar over the menu bar, and anything wider covers the status items to the right
    /// of a notch on a 13-inch Mac (on a 1372 pt display it spans 496 to 876 pt, clear of them in normal use).
    public static let expandedWidth: CGFloat = 380
    public static let expandedHeight: CGFloat = 130
    /// The card under the tabs: Now Playing, the widgets, the agents or the shelf. It sits at the bottom of the
    /// `expandedHeight` and the strip of tabs at the top, so a taller notch only makes the gap between them smaller.
    public static let cardHeight: CGFloat = 80
    /// The room under the card, before the dock's caption.
    public static let cardBottomGap: CGFloat = 6
    /// Beside a notch the tabs share the two strips either side of it (`IslandTabStrip`, about 97 pt each at 380 pt):
    /// at most this many pills a side, `tabPillWidth` wide, in a capsule with 2 pt of padding, `tabEdgeInset` in from
    /// the island's edge (the card's own inset, so the two line up).
    public static let tabPillsPerSide = 2
    public static let tabPillWidth: CGFloat = 26
    public static let tabEdgeInset: CGFloat = 14
    /// The width of a capsule of `count` pills.
    public static func tabCapsuleWidth(pills count: Int) -> CGFloat {
        CGFloat(count) * tabPillWidth + 4
    }

    public let expandedWidth: CGFloat
    public let expandedHeight: CGFloat
    public let alertWidth: CGFloat
    public let alertHeight: CGFloat
    public let screenFrame: CGRect

    public init(screen: NSScreen? = nil) {
        let defaultScreen: NSScreen? = {
            if let notchScreen = NSScreen.screens.first(where: { s in
                if let left = s.auxiliaryTopLeftArea, let right = s.auxiliaryTopRightArea {
                    return right.origin.x > left.maxX
                }
                return false
            }) {
                return notchScreen
            }
            return NSScreen.screens.first ?? NSScreen.main
        }()
        let resolvedScreen = screen ?? defaultScreen
        let frame = resolvedScreen?.frame ?? CGRect(x: 0, y: 0, width: 1920, height: 1080)
        var notch: CGRect?
        if let s = resolvedScreen,
           let left = s.auxiliaryTopLeftArea,
           let right = s.auxiliaryTopRightArea,
           right.origin.x > left.maxX {
            notch = CGRect(x: left.maxX, y: frame.maxY - left.height, width: right.origin.x - left.maxX, height: left.height)
        }
        self.init(screenFrame: frame, notch: notch)
    }

    /// The geometry of a display with this frame and, if it has one, this notch (in screen coordinates). What
    /// `init(screen:)` reads from an `NSScreen`; tests give the numbers directly.
    public init(screenFrame frame: CGRect, notch: CGRect?) {
        self.screenFrame = frame
        if let notch {
            self.hasNotch = true
            self.notchRect = notch
            self.idleWidth = notch.width
            self.idleHeight = notch.height
        } else {
            self.hasNotch = false
            let idleW: CGFloat = 110
            let idleH: CGFloat = 8
            let notchX = frame.midX - idleW / 2
            let notchY = frame.maxY - idleH
            self.notchRect = CGRect(x: notchX, y: notchY, width: idleW, height: idleH)
            self.idleWidth = idleW
            self.idleHeight = idleH
        }

        self.expandedWidth = Self.expandedWidth
        self.expandedHeight = Self.expandedHeight
        self.alertWidth = 280
        self.alertHeight = 36
    }

    /// Computes the exact window frame in screen coordinates.
    public func windowFrame(isExpanded: Bool) -> CGRect {
        let width = isExpanded ? expandedWidth : idleWidth
        let height = isExpanded ? expandedHeight : idleHeight
        let x = notchRect.midX - width / 2
        let y = screenFrame.maxY - height
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Effective vertical height of the alert HUD (accommodating hardware notch cutout).
    public var effectiveAlertHeight: CGFloat {
        hasNotch ? (notchRect.height + alertHeight) : alertHeight
    }

    /// Computes the window frame for the transient alert capsule.
    public var alertFrame: CGRect {
        let h = effectiveAlertHeight
        let x = notchRect.midX - alertWidth / 2
        let y = screenFrame.maxY - h
        return CGRect(x: x, y: y, width: alertWidth, height: h)
    }

    /// Computes the window frame for the idle notch indicator.
    public var idleFrame: CGRect {
        let h = hasNotch ? idleHeight : max(idleHeight, 22)
        let x = notchRect.midX - idleWidth / 2
        let y = screenFrame.maxY - h
        return CGRect(x: x, y: y, width: idleWidth, height: h)
    }

    /// Computes the window frame for the expanded drop shelf.
    public var expandedFrame: CGRect {
        windowFrame(isExpanded: true)
    }

    // MARK: Sizes that depend on what the open island shows

    /// The tray of tool buttons under the open island, with the line above it that names the button under the pointer.
    public static let dockHeight: CGFloat = 66
    /// The dock's icons: `IslandDockLayout.maxPinned` tools and All Tools, 8 pt apart, with a rule before the last,
    /// in a tray 14 pt in from the island's edge with 5 pt of padding (`dockRowRoom`).
    public static let dockIconSize: CGFloat = 36
    public static let dockIconSpacing: CGFloat = 8
    public static let dockSideInset: CGFloat = 14
    public static let dockTrayPadding: CGFloat = 5
    public static let dockRuleWidth: CGFloat = 3
    /// The width the dock's row needs with `tools` icons on it (All Tools is one of them) and, if there are tools, the
    /// rule before the last.
    public static func dockRowWidth(icons: Int) -> CGFloat {
        guard icons > 0 else { return 0 }
        let items = icons + (icons > 1 ? 1 : 0)
        return CGFloat(icons) * dockIconSize + (icons > 1 ? dockRuleWidth : 0) + CGFloat(items - 1) * dockIconSpacing
    }
    /// What the tray inside the island leaves for that row.
    public static var dockRowRoom: CGFloat {
        expandedWidth - 2 * dockSideInset - 2 * dockTrayPadding
    }

    /// The strip of tabs at the top of the open island: beside a notch the notch's own row, otherwise a row of its own
    /// with a little room above it.
    public var tabStripHeight: CGFloat {
        hasNotch ? notchRect.height : 36
    }

    /// The strip at the top of a page with its title and its back and close buttons. Beside a notch it is the notch's
    /// own row; without one it is a row of its own.
    public var pageHeaderHeight: CGFloat {
        hasNotch ? notchRect.height + 4 : 44
    }

    /// The room a page's content gets: what it asks for, less on a display too small for it.
    public func pageContentSize(for page: IslandPage) -> CGSize {
        let wanted = page.contentSize
        // Never wider than the island, whatever the page asks for: it must not cover the menu bar's status items.
        let width = min(wanted.width, expandedWidth, max(160, screenFrame.width - 40))
        let height = min(wanted.height, max(160, screenFrame.height - pageHeaderHeight - 90))
        return CGSize(width: width, height: height)
    }

    /// The size of the open island: 380 × 130 for what is going on (taller by the dock when it has one), or a page's.
    public func expandedSize(page: IslandPage?, showsDock: Bool) -> CGSize {
        if let page {
            let content = pageContentSize(for: page)
            return CGSize(width: content.width, height: pageHeaderHeight + content.height)
        }
        return CGSize(width: expandedWidth, height: expandedHeight + (showsDock ? Self.dockHeight : 0))
    }

    /// The open island in screen coordinates: hanging from the top edge, centred on the notch.
    public func expandedFrame(page: IslandPage?, showsDock: Bool) -> CGRect {
        let size = expandedSize(page: page, showsDock: showsDock)
        return CGRect(x: notchRect.midX - size.width / 2, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }

    /// The window the island is drawn in. It is as large as the open island with its dock while no page is open,
    /// and exactly a page's size while one is, so a page costs nothing until it is opened.
    public func canvasFrame(page: IslandPage?) -> CGRect {
        expandedFrame(page: page, showsDock: true)
    }

    /// Effective width for Idle capsule when media (Now Playing) is active.
    public var nowPlayingIdleWidth: CGFloat {
        idleWidth + (hasNotch ? 56 : 50)
    }

    /// Effective height for Idle capsule when media (Now Playing) is active.
    public var nowPlayingIdleHeight: CGFloat {
        hasNotch ? (notchRect.height + 4) : 26
    }

    /// Width of the closed island while a focus timer runs: wider wings, so the time fits beside the notch.
    public var timerIdleWidth: CGFloat {
        idleWidth + (hasNotch ? 104 : 96)
    }

    /// The closed island's frame while something runs next to the notch (a timer, or else playing media).
    public func compactActivityFrame(showsTimer: Bool) -> CGRect {
        let w = showsTimer ? timerIdleWidth : nowPlayingIdleWidth
        let h = nowPlayingIdleHeight
        return CGRect(x: notchRect.midX - w / 2, y: screenFrame.maxY - h, width: w, height: h)
    }

    /// Computes the window frame for the Idle Now Playing capsule.
    public var nowPlayingIdleFrame: CGRect {
        let w = nowPlayingIdleWidth
        let h = nowPlayingIdleHeight
        let x = notchRect.midX - w / 2
        let y = screenFrame.maxY - h
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
