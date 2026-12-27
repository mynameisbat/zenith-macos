import AppKit
import Foundation
import Observation
import SwiftUI
import ZenithFoundation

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
@Observable
public final class ZenithIslandState {
    public static let shared = ZenithIslandState()

    /// What the window has to follow inside the assignment that makes it, with the new value and before it is stored.
    /// Observation would report it a turn later: too late for the canvas, which must have grown before SwiftUI draws a
    /// page, and for the panel's mode, which must not trail an expansion by a visible frame. Everything else is
    /// followed with `ObservationSubscription`.
    ///
    /// Reported before the change begins for observers (`change`), never from a `willSet`: growing the canvas draws the
    /// island at once, and drawn in the middle of a change it kept the old value. System then seemed to do nothing.
    public enum Change: Equatable, Sendable {
        /// `isExpanded`, `activeAlert` or `isDropTargeted` is changing.
        case presentation(isExpanded: Bool, hasActiveAlert: Bool, isDropTargeted: Bool)
        case page(IslandPage?)
    }

    /// Called only when a value differs from the one held. `ZenithIslandWindowController` sets it.
    @ObservationIgnored public var onChange: (@MainActor (Change) -> Void)?

    /// `.presentation` as the island is now.
    public var presentation: Change {
        .presentation(isExpanded: isExpanded, hasActiveAlert: activeAlert != nil, isDropTargeted: isDropTargeted)
    }

    private struct Followed {
        var isExpanded = false
        var isDropTargeted = false
        var activeAlert: IslandAlert?
        var page: IslandPage?
        var presentation: Change {
            .presentation(isExpanded: isExpanded, hasActiveAlert: activeAlert != nil, isDropTargeted: isDropTargeted)
        }
    }
    @ObservationIgnored private var followed = Followed()

    private func change<Value: Equatable>(
        _ property: KeyPath<ZenithIslandState, Value>, _ field: WritableKeyPath<Followed, Value>, to value: Value,
        reporting report: (Followed) -> Change
    ) {
        guard value != followed[keyPath: field] else { return }
        var next = followed
        next[keyPath: field] = value
        onChange?(report(next))
        withMutation(keyPath: property) { followed[keyPath: field] = value }
    }

    public var isExpanded: Bool {
        get { access(keyPath: \.isExpanded); return followed.isExpanded }
        set { change(\.isExpanded, \.isExpanded, to: newValue, reporting: \.presentation) }
    }
    public var isHovered: Bool = false
    /// The closed island is drawn slightly larger: the pointer is on it and it is about to open.
    public var isHoverEmphasized: Bool = false
    public var isDropTargeted: Bool {
        get { access(keyPath: \.isDropTargeted); return followed.isDropTargeted }
        set { change(\.isDropTargeted, \.isDropTargeted, to: newValue, reporting: \.presentation) }
    }
    public var isDraggingOut: Bool = false
    /// A context menu opened from the open island is showing. The pointer is on the menu, outside the island, and
    /// leaving must not close it: the island used to close under the menu, so a Move Left or Remove from Dock took
    /// effect out of sight. `ZenithIslandWindowController` sets it from the menu-tracking notifications.
    @ObservationIgnored public var isShowingContextMenu = false
    public var isEnabled: Bool = true
    public var isRimLightVisible: Bool = false
    public var droppedItems: [IslandDropItem] = [] {
        didSet {
            // However an item left the shelf, a file the shelf made for it goes too.
            for file in Set(oldValue.compactMap(\.fileURL)).subtracting(droppedItems.compactMap(\.fileURL)) {
                shelfFiles.discard(file)
            }
        }
    }
    /// Holds the files of what was dropped without one. Tests pass their own.
    @ObservationIgnored var shelfFiles = ShelfFileStore.shared
    public var activeAlert: IslandAlert? {
        get { access(keyPath: \.activeAlert); return followed.activeAlert }
        set { change(\.activeAlert, \.activeAlert, to: newValue, reporting: \.presentation) }
    }
    public var previewItem: IslandDropItem? = nil
    public var nowPlayingTrack: NowPlayingTrack? = nil {
        didSet { playbackPosition = nowPlayingTrack?.position ?? 0 }
    }
    /// Where that track is, in seconds. It is apart from the track so that moving it redraws the player card only, and
    /// because two tracks a second apart compare equal and would redraw nothing. `NowPlayingService` moves it while
    /// `showsPlaybackPosition`.
    public var playbackPosition: TimeInterval = 0
    public var activeTab: IslandExpandedTab = .shelf
    /// The page the island has grown into, or `nil` while it shows its tabs. See `openPage`.
    public private(set) var page: IslandPage? {
        get { access(keyPath: \.page); return followed.page }
        set { change(\.page, \.page, to: newValue) { .page($0.page) } }
    }

    // Widgets (written by `FocusTimerService`, `CalendarWidgetModel` and `IslandWidgetSettings`).
    public var focusTimer: FocusTimerSnapshot? = nil
    /// Keep awake while it holds the Mac awake (and the island indicator is on); see `KeepAwakeService`.
    public var keepAwake: KeepAwakeSnapshot? = nil
    public var upcomingEvent: UpcomingEvent? = nil
    public var calendarAccess: CalendarAccessState = .notDetermined
    public var showsTimerWidget: Bool = false
    public var showsCalendarWidget: Bool = false
    public var showsNetworkWidget: Bool = false

    // AI agents (written by `AIAgentMonitor`): the tools worth a card, and whether the feature is on at all.
    public var aiAgents: [AIAgentSnapshot] = []
    public var showsAIAgentsTab: Bool = false

    /// The open island has its dock of tools under what is going on (written by `IslandWidgetSettings`). (The name
    /// is from when the tools were a tab.)
    public var showsToolsTab: Bool = false
    /// Where a page's back button leads: the page this one was opened from, or `nil` for the island itself.
    public private(set) var backPage: IslandPage? = nil

    // Behaviour (written by `IslandWidgetSettings`).
    /// Swipes on the island close it and change track.
    @ObservationIgnored public var allowsScrollGestures: Bool = true
    /// The island steps aside while a full-screen app has the display.
    public var hidesInFullscreen: Bool = true
    /// A full-screen app has the display and the island is out of the way: nothing is drawn and hover does nothing.
    public private(set) var isHiddenForFullscreen: Bool = false

    /// Whether the expanded island has a Widgets tab.
    public var showsWidgets: Bool {
        showsTimerWidget || showsCalendarWidget || showsNetworkWidget
    }

    /// How long the pointer must rest on the closed island before it opens. Zero opens at once.
    @ObservationIgnored public var hoverOpenDelay: TimeInterval = 0.25
    /// Whether a resting pointer opens the closed island at all. Both are set from `IslandWidgetSettings`.
    @ObservationIgnored public var opensOnHover: Bool = false
    /// Whether the user asked macOS to reduce motion; the closed island then does not swell under the pointer.
    @ObservationIgnored public var prefersReducedMotion: @MainActor () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Closed by hand with the pointer still on it: hover must not open it again until the pointer has left.
    @ObservationIgnored public private(set) var isHoverSuppressed = false

    /// Growing, the island swings a little past its size and settles; shrinking, it goes straight to the notch it
    /// hugs and never past it.
    public static let openingAnimation = Animation.spring(response: 0.42, dampingFraction: 0.74)
    public static let closingAnimation = Animation.spring(response: 0.28, dampingFraction: 1)

    @ObservationIgnored private var hoverOpenTask: Task<Void, Never>?
    @ObservationIgnored private var collapseTimer: Task<Void, Never>?
    @ObservationIgnored private var dragOutTimer: Task<Void, Never>?
    @ObservationIgnored private var rimLightFadeTask: Task<Void, Never>?
    @ObservationIgnored private var alertDismissTask: Task<Void, Never>?
    @ObservationIgnored private var alertDismissWorkItem: DispatchWorkItem?

    public init() {}

    // MARK: - Encapsulated State Predicates (Clean Code G28, G29)

    /// Whether a notice can be drawn on the island now: it is on, not hidden by a full-screen app, and not showing
    /// a page. Otherwise the app's toasts use the floating panel.
    public var showsNotices: Bool {
        isEnabled && !isHiddenForFullscreen && page == nil
    }

    /// Shows a notice somewhere else, and reads it aloud, while the island is on but cannot draw it (`showsNotices`).
    /// `ZenithIslandWindowController` sets it to the floating toast.
    @ObservationIgnored public var noticeFallback: (@MainActor (_ alert: IslandAlert, _ duration: TimeInterval) -> Void)?
    /// Looks again whether a full-screen app has the display. Asked before each notice: an app can take the whole
    /// display without anything reporting it (a game going full screen), and the notice would be drawn over it.
    @ObservationIgnored public var recheckFullscreen: (@MainActor () -> Void)?

    /// False while the screen is locked or asleep or another user has the Mac (`SystemActivity`): nothing is polled
    /// or refreshed then.
    public var isSystemVisible = true

    /// Whether the player card, the only thing that shows the position, is on screen.
    public var showsPlaybackPosition: Bool {
        isSystemVisible && isEnabled && isExpanded && page == nil && activeAlert == nil && !isHiddenForFullscreen && currentTab == .nowPlaying
    }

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

    /// The pointer reached the island. An open island stays open; a closed one swells at once, and with
    /// `opensOnHover` opens after `hoverOpenDelay` if the pointer is still there. A dragged file opens it at once.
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
        if isDropTargeted || (opensOnHover && hoverOpenDelay <= 0) {
            open()
            return
        }
        guard !isHoverSuppressed, hoverOpenTask == nil else { return }
        if !prefersReducedMotion() {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                isHoverEmphasized = true
            }
        }
        guard opensOnHover else { return }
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
            open()
        }
    }
}
