import AppKit
import Foundation
import Combine
import SwiftUI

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

/// Represents an item stored in the Dynamic Island's Drop Shelf.
public struct IslandDropItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let fileURL: URL?
    public let textContent: String?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        name: String,
        fileURL: URL? = nil,
        textContent: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.fileURL = fileURL
        self.textContent = textContent
        self.timestamp = timestamp
    }

    public static func == (lhs: IslandDropItem, rhs: IslandDropItem) -> Bool {
        lhs.id == rhs.id
    }

    /// Lowercased file extension, or empty string if not a file URL.
    public var fileExtension: String {
        fileURL?.pathExtension.lowercased() ?? ""
    }

    /// Whether this item represents a previewable visual image format.
    public var isImageFile: Bool {
        let ext = fileExtension
        return ["png", "jpg", "jpeg", "heic", "heif", "webp", "gif", "tiff", "tif", "bmp", "svg", "ico", "icns"].contains(ext)
    }

    /// Whether this item represents readable text, markdown, or code source.
    public var isTextOrCodeFile: Bool {
        let ext = fileExtension
        return ["txt", "md", "markdown", "swift", "json", "js", "ts", "py", "sh", "zsh", "bash", "html", "css", "c", "cpp", "h", "hpp", "xml", "yaml", "yml", "csv", "log"].contains(ext)
    }

    /// Whether this item represents audio or video media.
    public var isAudioOrVideoFile: Bool {
        let ext = fileExtension
        return ["mp4", "mov", "m4v", "avi", "mkv", "mp3", "wav", "m4a", "flac", "aac", "ogg"].contains(ext)
    }

    /// Whether this item represents a PDF document.
    public var isPDF: Bool {
        fileExtension == "pdf"
    }

    /// Formatted file size string (e.g. "2.4 MB") if this item points to a valid file on disk.
    public var formattedFileSize: String? {
        guard let fileURL = fileURL else { return nil }
        if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]), let size = values.fileSize {
            return SystemCleanerService.formatBytes(Int64(size))
        }
        return nil
    }

    /// Pixel dimensions (width, height) extracted via ImageIO without loading full bitmap into memory.
    public var imageDimensions: CGSize? {
        guard isImageFile, let fileURL = fileURL, let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else {
            return nil
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    /// Safe text snippet extracted from payload or disk without exceeding memory bounds.
    public var textSnippet: String? {
        if let text = textContent, !text.isEmpty {
            return text
        }
        guard isTextOrCodeFile, let fileURL = fileURL else { return nil }
        if let handle = try? FileHandle(forReadingFrom: fileURL) {
            defer { try? handle.close() }
            let data = handle.readData(ofLength: 4096)
            if let str = String(data: data, encoding: .utf8) {
                return str
            }
        }
        return nil
    }
}

/// Mode for the expanded Dynamic Island view.
public enum IslandExpandedTab: String, Sendable, Equatable, CaseIterable {
    case shelf
    case nowPlaying
    /// The focus timer and the next calendar event.
    case widgets
    /// Coding agents at work (`AIAgentMonitor`).
    case aiAgents
}

/// Represents a transient alert HUD shown inside the notch capsule.
public struct IslandAlert: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let icon: String
    public let title: String
    public let subtitle: String?
    public let tintColor: Color?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        icon: String,
        title: String,
        subtitle: String? = nil,
        tintColor: Color? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.tintColor = tintColor
        self.timestamp = timestamp
    }

    /// Dynamic theme color for this alert HUD (e.g. green for MagSafe charging, amber for low battery).
    public var resolvedColor: Color {
        if let tintColor = tintColor { return tintColor }
        if icon.contains("bolt") {
            return Color(red: 0.19, green: 0.82, blue: 0.35) // Apple charging green
        } else if icon.contains("battery.25") {
            return Color(red: 1.0, green: 0.62, blue: 0.04) // Warning amber
        } else {
            return Color(red: 0.98, green: 0.45, blue: 0.09) // Default Zenith flame accent
        }
    }
}

/// State controller managing Dynamic Island expansion, hover timers, and drop shelf items.
@MainActor
public final class ZenithIslandState: ObservableObject {
    public static let shared = ZenithIslandState()

    @Published public var isExpanded: Bool = false
    @Published public var isHovered: Bool = false
    /// The closed island is drawn slightly larger: the pointer is on it and it is about to open.
    @Published public var isHoverEmphasized: Bool = false
    @Published public var isDropTargeted: Bool = false
    @Published public var isDraggingOut: Bool = false
    /// A context menu opened from the open island is showing. The pointer is on the menu, outside the island, and
    /// leaving must not close it: the island used to close under the menu, so a Move Left or Remove from Dock took
    /// effect out of sight. `ZenithIslandWindowController` sets it from the menu-tracking notifications.
    public var isShowingContextMenu = false
    @Published public var isEnabled: Bool = true
    @Published public var isRimLightVisible: Bool = false
    @Published public var droppedItems: [IslandDropItem] = [] {
        didSet {
            // However an item left the shelf, a file the shelf made for it goes too.
            for file in Set(oldValue.compactMap(\.fileURL)).subtracting(droppedItems.compactMap(\.fileURL)) {
                shelfFiles.discard(file)
            }
        }
    }
    /// Holds the files of what was dropped without one. Tests pass their own.
    var shelfFiles = ShelfFileStore.shared
    @Published public var activeAlert: IslandAlert? = nil
    @Published public var previewItem: IslandDropItem? = nil
    @Published public var nowPlayingTrack: NowPlayingTrack? = nil
    @Published public var activeTab: IslandExpandedTab = .shelf
    /// The page the island has grown into, or `nil` while it shows its tabs. See `openPage`.
    @Published public private(set) var page: IslandPage? = nil

    // Widgets (written by `FocusTimerService`, `CalendarWidgetModel` and `IslandWidgetSettings`).
    @Published public var focusTimer: FocusTimerSnapshot? = nil
    /// Keep awake while it holds the Mac awake (and the island indicator is on); see `KeepAwakeService`.
    @Published public var keepAwake: KeepAwakeSnapshot? = nil
    @Published public var upcomingEvent: UpcomingEvent? = nil
    @Published public var calendarAccess: CalendarAccessState = .notDetermined
    @Published public var showsTimerWidget: Bool = false
    @Published public var showsCalendarWidget: Bool = false
    @Published public var showsNetworkWidget: Bool = false

    // AI agents (written by `AIAgentMonitor`): the tools worth a card, and whether the feature is on at all.
    @Published public var aiAgents: [AIAgentSnapshot] = []
    @Published public var showsAIAgentsTab: Bool = false

    /// The open island has its dock of tools under what is going on (written by `IslandWidgetSettings`). (The name
    /// is from when the tools were a tab.)
    @Published public var showsToolsTab: Bool = false
    /// Where a page's back button leads: the page this one was opened from, or `nil` for the island itself.
    @Published public private(set) var backPage: IslandPage? = nil

    // Behaviour (written by `IslandWidgetSettings`).
    /// Swipes on the island open, close and change track.
    public var allowsScrollGestures: Bool = true
    /// The island steps aside while a full-screen app has the display.
    @Published public var hidesInFullscreen: Bool = true
    /// A full-screen app has the display and the island is out of the way: nothing is drawn and hover does nothing.
    @Published public private(set) var isHiddenForFullscreen: Bool = false

    /// Whether the expanded island has a Widgets tab.
    public var showsWidgets: Bool {
        showsTimerWidget || showsCalendarWidget || showsNetworkWidget
    }

    /// How long the pointer must stay on the closed island before it opens, so a pointer that only crosses the menu
    /// bar does not throw it open. Zero opens at once. Set from `IslandWidgetSettings.hoverOpenDelay`.
    public var hoverOpenDelay: TimeInterval = 0.25
    /// Whether the user asked macOS to reduce motion; the closed island then does not swell under the pointer.
    public var prefersReducedMotion: @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Set when the island was closed by hand with the pointer still on it: hover must not throw it open again
    /// until the pointer has left.
    public private(set) var isHoverSuppressed = false

    /// Growing, the island swings a little past its size and settles; shrinking, it goes straight to the notch it
    /// hugs and never past it.
    public static let openingAnimation = Animation.spring(response: 0.42, dampingFraction: 0.74)
    public static let closingAnimation = Animation.spring(response: 0.28, dampingFraction: 1)

    private var hoverOpenTask: Task<Void, Never>?
    private var collapseTimer: Task<Void, Never>?
    private var dragOutTimer: Task<Void, Never>?
    private var rimLightFadeTask: Task<Void, Never>?
    private var alertDismissTask: Task<Void, Never>?
    private var alertDismissWorkItem: DispatchWorkItem?

    public init() {}

    // MARK: - Encapsulated State Predicates (Clean Code G28, G29)

    /// Whether a notice can be drawn on the island now: it is on, not hidden by a full-screen app, and not showing
    /// a page. Otherwise the app's toasts use the floating panel.
    public var showsNotices: Bool {
        isEnabled && !isHiddenForFullscreen && page == nil
    }

    /// Shows a notice somewhere else, and reads it aloud, while the island is on but cannot draw it (`showsNotices`).
    /// `ZenithIslandWindowController` sets it to the floating toast.
    public var noticeFallback: (@MainActor (_ alert: IslandAlert, _ duration: TimeInterval) -> Void)?
    /// Looks again whether a full-screen app has the display. Asked before each notice: an app can take the whole
    /// display without anything reporting it (a game going full screen), and the notice would be drawn over it.
    public var recheckFullscreen: (@MainActor () -> Void)?

    /// True when the user is actively interacting with the island via hover, drag, drop, or active preview.
    public var isActivelyEngaged: Bool {
        isHovered || isDropTargeted || isDraggingOut || (previewItem != nil)
    }

    /// True when the island has no active hover, drag, drop gestures, or active preview.
    public var isCompletelyIdle: Bool {
        !isActivelyEngaged
    }

    /// True when the island is eligible to expand purely by hovering.
    public var isEligibleForHoverExpansion: Bool {
        isHovered && !isDropTargeted && !isDraggingOut && (previewItem == nil)
    }

    // MARK: - Drop Item Quick Preview Controls

    /// Opens the floating preview panel for the specified item.
    public func showPreview(for item: IslandDropItem) {
        self.previewItem = item
        self.isExpanded = true
        self.isHovered = true
        self.collapseTimer?.cancel()
        self.collapseTimer = nil
    }

    /// Dismisses any active item preview card.
    public func dismissPreview() {
        self.previewItem = nil
    }

    /// Toggles the preview state for the specified item.
    public func togglePreview(for item: IslandDropItem) {
        if previewItem?.id == item.id {
            dismissPreview()
        } else {
            showPreview(for: item)
        }
    }

    /// Displays a transient alert HUD directly in the notch capsule for 1.8 seconds, then smoothly collapses back.
    /// While the island is on but cannot draw it, the notice goes to `noticeFallback`.
    public func triggerAlert(icon: String, title: String, subtitle: String? = nil, duration: TimeInterval = 1.8, tintColor: Color? = nil) {
        guard isEnabled else { return }
        let alert = IslandAlert(icon: icon, title: title, subtitle: subtitle, tintColor: tintColor)
        recheckFullscreen?()
        // The island is out of the way of a full-screen app, or a page is being worked in: a notice would take the
        // page's place and throw away what it shows (a scrolled list, a half-typed search).
        if !showsNotices, let noticeFallback {
            noticeFallback(alert, duration)
            return
        }
        guard showsNotices else {
            AccessibilityAnnouncer.announce(subtitle.map { "\(title). \($0)" } ?? title)
            return
        }
        alertDismissWorkItem?.cancel()
        alertDismissTask?.cancel()
        AccessibilityAnnouncer.announce(subtitle.map { "\(title). \($0)" } ?? title)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            self.activeAlert = alert
            self.isRimLightVisible = true
        }

        let delay = max(0.05, duration)
        if duration <= 0.5 {
            let workItem = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    self.activeAlert = nil
                    if !self.isExpanded {
                        self.isRimLightVisible = false
                    }
                }
            }
            self.alertDismissWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        } else {
            let nanos = UInt64(delay * 1_000_000_000)
            alertDismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: nanos)
                guard let self = self, !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    self.activeAlert = nil
                    if !self.isExpanded {
                        self.isRimLightVisible = false
                    }
                }
            }
        }
    }

    /// Takes the island off the display while a full-screen app has it, and brings it back afterwards.
    public func setHiddenForFullscreen(_ hidden: Bool) {
        guard hidden != isHiddenForFullscreen else { return }
        if hidden {
            hoverOpenTask?.cancel()
            hoverOpenTask = nil
            collapseTimer?.cancel()
            collapseTimer = nil
            isHovered = false
            isHoverEmphasized = false
            isHoverSuppressed = false
            if !isDropTargeted, !isDraggingOut, previewItem == nil {
                page = nil
                backPage = nil
                isExpanded = false
                isRimLightVisible = false
            }
        }
        isHiddenForFullscreen = hidden
    }

    /// Immediately cancels and dismisses any active transient alert HUD.
    public func dismissAlert() {
        alertDismissWorkItem?.cancel()
        alertDismissWorkItem = nil
        alertDismissTask?.cancel()
        alertDismissTask = nil
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            self.activeAlert = nil
            if !self.isExpanded {
                self.isRimLightVisible = false
            }
        }
    }

    /// The pointer reached the island. An open island stays open; a closed one swells at once and opens after
    /// `hoverOpenDelay` if the pointer is still there. A file dragged onto it opens it without waiting.
    public func onMouseEnter() {
        guard !isHiddenForFullscreen else { return }
        collapseTimer?.cancel()
        collapseTimer = nil
        rimLightFadeTask?.cancel()
        rimLightFadeTask = nil
        isHovered = true

        guard !isExpanded else {
            if !isRimLightVisible { scheduleRimLight() }
            return
        }
        guard hoverOpenDelay > 0, !isDropTargeted else {
            open()
            return
        }
        guard !isHoverSuppressed, hoverOpenTask == nil else { return }
        if !prefersReducedMotion() {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                isHoverEmphasized = true
            }
        }
        let nanos = UInt64(hoverOpenDelay * 1_000_000_000)
        hoverOpenTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard let self = self, !Task.isCancelled else { return }
            self.hoverOpenTask = nil
            // The pointer may have gone while this waited.
            guard self.isHovered else { return }
            self.open()
        }
    }

    /// Opens the island now, as a click on it does. Leaving with the pointer closes it again.
    public func open() {
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        collapseTimer?.cancel()
        collapseTimer = nil
        isHovered = true
        isHoverEmphasized = false
        isHoverSuppressed = false
        guard !isExpanded else { return }
        pinTabForOpening()
        isRimLightVisible = false
        withAnimation(Self.openingAnimation) {
            isExpanded = true
        }
        scheduleRimLight()
    }

    /// Fixes the tab the island opens on before it starts to open. `activeTab` is only a preference: with the default
    /// one (or one that has gone) the resolved tab depends on what exists, and Now Playing or the AI agents arriving
    /// while the island grows changed it halfway, cross-fading two cards. The tab the island would show right now
    /// becomes the chosen one, so the open morph has one card in it from the first frame. (A file being dragged over
    /// is not part of this: the drop target is shown for as long as it is.)
    func pinTabForOpening() {
        activeTab = Self.resolvedTab(
            active: activeTab,
            hasTrack: nowPlayingTrack != nil,
            hasShelfItems: !droppedItems.isEmpty,
            showsWidgets: showsWidgets,
            showsAIAgents: showsAIAgentsTab,
            isDropTargeted: false
        )
    }

    /// Grows the island into `newPage` and keeps it open: a page does not close when the pointer leaves it.
    public func openPage(_ newPage: IslandPage) {
        guard isEnabled, !isHiddenForFullscreen else { return }
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        collapseTimer?.cancel()
        collapseTimer = nil
        isHoverEmphasized = false
        isHoverSuppressed = false
        // One step of history: a page opened from another page goes back to it.
        let previous = page == newPage ? backPage : page
        if !isExpanded { pinTabForOpening() }
        withAnimation(Self.openingAnimation) {
            backPage = previous
            page = newPage
            isExpanded = true
        }
        scheduleRimLight()
    }

    /// Goes back one step: to the page this one was opened from, else to the island as it opens (what is going
    /// on, and the dock). If the pointer is then no longer on the smaller island, it closes as after any hover.
    public func closePage() {
        guard page != nil else { return }
        if let previous = backPage {
            withAnimation(Self.closingAnimation) {
                backPage = nil
                page = previous
            }
            return
        }
        withAnimation(Self.closingAnimation) {
            page = nil
        }
        if !isHovered { onMouseLeave() }
    }

    /// Closes the island now, as a swipe up on it does. The pointer is usually still on it, so hover stays quiet
    /// until `pointerLeft()`. An island that is holding a dragged file or a preview stays open.
    public func close() {
        guard isExpanded, !isDropTargeted, !isDraggingOut, previewItem == nil else { return }
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        collapseTimer?.cancel()
        collapseTimer = nil
        rimLightFadeTask?.cancel()
        rimLightFadeTask = nil
        isHovered = false
        isHoverEmphasized = false
        isHoverSuppressed = true
        withAnimation(Self.closingAnimation) {
            isRimLightVisible = false
            isExpanded = false
            page = nil
            backPage = nil
        }
    }

    /// The pointer is off the island: hover works again.
    public func pointerLeft() {
        isHoverSuppressed = false
    }

    /// Whether a left click should open the closed island now instead of waiting out `hoverOpenDelay`: the pointer
    /// is on the island as it is drawn, the island is closed and showing (not hidden for full screen, no notice on
    /// it). A click anywhere else is not the island's and must reach whatever is under it.
    public func opensOnClick(pointerOnIsland: Bool) -> Bool {
        pointerOnIsland && isEnabled && isHovered && !isExpanded && !isHiddenForFullscreen
            && activeAlert == nil && !isDraggingOut
    }

    /// A left click at the pointer. Opens the closed island and returns true when `opensOnClick` allows it, so the
    /// caller can keep the click; otherwise changes nothing and returns false.
    @discardableResult
    public func handleClick(pointerOnIsland: Bool) -> Bool {
        guard opensOnClick(pointerOnIsland: pointerOnIsland) else { return false }
        open()
        return true
    }

    /// Waits for a hover opening in flight, if any. For tests.
    func waitForHoverOpening() async {
        await hoverOpenTask?.value
    }

    /// The rim light fades in only once the opening morph has settled (280 ms), so no border shows during the morph
    /// or on a quick re-hover.
    private func scheduleRimLight() {
        rimLightFadeTask?.cancel()
        rimLightFadeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 280_000_000)
            guard let self = self, !Task.isCancelled, self.isExpanded else { return }
            withAnimation(.easeInOut(duration: 0.22)) {
                self.isRimLightVisible = true
            }
        }
    }

    public func onMouseLeave() {
        isHovered = false
        hoverOpenTask?.cancel()
        hoverOpenTask = nil
        if isHoverEmphasized {
            withAnimation(.spring(response: 0.26, dampingFraction: 1)) {
                isHoverEmphasized = false
            }
        }
        // Never collapse or hide rim light if user is currently interacting with an item preview
        guard previewItem == nil else { return }
        // A page stays until it is closed: the pointer leaves it for a confirmation, or just to read something else.
        guard page == nil else { return }
        guard !isShowingContextMenu else { return }

        // Instantly hide rim light when leaving so border never leaks or flashes on rapid re-hover
        rimLightFadeTask?.cancel()
        rimLightFadeTask = nil
        withAnimation(.linear(duration: 0.04)) {
            isRimLightVisible = false
        }

        // Delay collapse slightly to prevent jitter when cursor skims edges
        collapseTimer?.cancel()
        collapseTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000) // 300ms grace period
            guard let self = self, !Task.isCancelled else { return }
            if self.isCompletelyIdle && self.isExpanded && self.page == nil {
                withAnimation(Self.closingAnimation) {
                    self.isExpanded = false
                }
            }
        }
    }

    public func beginDragOut() {
        collapseTimer?.cancel()
        collapseTimer = nil
        dragOutTimer?.cancel()
        isDraggingOut = true
        // Keep the shelf securely open during the drag-and-drop gesture across screens/apps
        dragOutTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000) // 4 seconds window
            guard let self = self, !Task.isCancelled else { return }
            self.isDraggingOut = false
            if !self.isHovered && !self.isDropTargeted {
                if self.isExpanded {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                        self.isExpanded = false
                    }
                }
            }
        }
    }

    public func endDragOut() {
        dragOutTimer?.cancel()
        dragOutTimer = nil
        isDraggingOut = false
        if !isHovered && !self.isDropTargeted {
            rimLightFadeTask?.cancel()
            withAnimation(.linear(duration: 0.04)) {
                isRimLightVisible = false
            }
            if isExpanded {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    isExpanded = false
                }
            }
        }
    }

    public func toggleExpanded() {
        if isExpanded {
            rimLightFadeTask?.cancel()
            isRimLightVisible = false
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                isExpanded = false
            }
        } else {
            onMouseEnter()
        }
    }

    public func addItem(name: String, fileURL: URL? = nil, textContent: String? = nil) {
        let item = IslandDropItem(name: name, fileURL: fileURL, textContent: textContent)
        droppedItems.insert(item, at: 0)
        // Keep shelf lean (max 8 items)
        if droppedItems.count > 8 {
            droppedItems.removeLast()
        }
    }

    /// Puts pictures that came without a file on the shelf, and returns how many: one that cannot be read or saved is
    /// left out.
    public func addPictures(_ pictures: [Data]) async -> Int {
        let files = await Task.detached(priority: .userInitiated) { [shelfFiles] in
            pictures.compactMap { try? shelfFiles.save(picture: $0) }
        }.value
        for file in files { addItem(name: file.lastPathComponent, fileURL: file) }
        return files.count
    }

    public func removeItem(id: UUID) {
        if previewItem?.id == id {
            dismissPreview()
        }
        droppedItems.removeAll { $0.id == id }
    }

    public func clearAll() {
        dismissPreview()
        droppedItems.removeAll()
    }
}
