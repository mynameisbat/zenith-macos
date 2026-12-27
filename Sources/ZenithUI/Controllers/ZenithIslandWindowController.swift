import AppKit
import SwiftUI
import ZenithCore
import ZenithFoundation

/// Orchestrates the Zenith Dynamic Island lifecycle, frame updates, and screen changes.
@MainActor
public final class ZenithIslandWindowController: NSObject {
    public static let shared = ZenithIslandWindowController()

    public enum DisplayMode: Equatable {
        case idle
        case alert
        case expanded
    }

    private(set) var panel: ZenithIslandPanel?
    private(set) public var geometry: ZenithIslandGeometry
    public var currentGeometry: ZenithIslandGeometry { geometry }
    private(set) public var currentMode: DisplayMode = .idle

    private var subscriptions: [ObservationSubscription] = []
    private var collapseTask: Task<Void, Never>?
    var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    var globalScrollMonitor: Any?
    private var fullscreenObservers: [NSObjectProtocol] = []
    private var menuObservers: [NSObjectProtocol] = []
    private var localScrollMonitor: Any?
    private var localClickMonitor: Any?
    /// Installed only while a page is open: a click anywhere else, or Escape, closes it.
    var pageOutsideClickMonitor: Any?
    var pageKeyMonitor: Any?
    var canvasShrinkTask: Task<Void, Never>?
    /// The open page's frame with a margin, kept under `mouseStateLock` for the mouse monitors.
    var pageInteractionRect: CGRect?
    private var lastPointerCoverCheck: TimeInterval = 0
    var pointerWatch = IslandPointerWatch()
    var fileDragWatch = IslandFileDragWatch()
    /// A drag carrying a file or text is in progress (`IslandFileDragWatch`), as of the last pointer poll.
    var isCarryingDrag = false
    let pointerTimer = IslandPointerTimer { interval, tick in
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            MainActor.assumeIsolated { tick() }
        }
        timer.tolerance = interval * 0.3
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }
    /// Installed only while the screen is not visible: a click is a sign that someone is back, see `systemVisibilityChanged`.
    private var wakeClickMonitor: Any?
    /// Called for mouse events that reach the island, a sign that someone is using the Mac.
    var onSignOfUse: (@MainActor () -> Void)?
    var scrollGesture = IslandScrollGesture()
    let mouseStateLock = NSLock()
    private(set) var isIgnoringMouseEvents: Bool = true

    override private init() {
        self.geometry = ZenithIslandGeometry()
        super.init()
    }

    /// Sets up and displays the Dynamic Island panel at the top edge of the primary display.
    public func setup() {
        guard panel == nil else { return }

        self.geometry = ZenithIslandGeometry()
        let initialFrame = geometry.canvasFrame(page: nil)

        let islandPanel = ZenithIslandPanel(
            contentRect: initialFrame,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        let islandView = ZenithDynamicIslandView(geometry: geometry)

        let hosted = ZenithIslandHostingView(rootView: islandView)
        hosted.autoresizingMask = [.width, .height]
        islandPanel.contentView = hosted
        islandPanel.setFrame(initialFrame, display: false)
        islandPanel.orderFrontRegardless()
        observeContextMenus()

        if let frameView = islandPanel.contentView?.superview {
            ZenithIslandHostingView.enableFrameHitTestPassthrough(for: frameView)
        }

        self.panel = islandPanel
        self.currentMode = .idle
        mouseStateLock.lock()
        self.isIgnoringMouseEvents = true
        mouseStateLock.unlock()

        ZenithIslandState.shared.recheckFullscreen = { [weak self] in self?.updateFullscreenVisibility() }
        ZenithIslandState.shared.noticeFallback = { alert, duration in
            ToastHUDController.shared.showFloating(message: alert.title, icon: alert.icon, subtitle: alert.subtitle, duration: duration)
        }

        let state = ZenithIslandState.shared

        // Expansion, alerts, the drop target and pages: followed inside the assignment (`ZenithIslandState.onChange`).
        state.onChange = { [weak self] change in self?.apply(change) }
        apply(state.presentation)

        // Observe Now Playing track changes to ensure island panel orders front and hit targets update
        subscriptions.append(.observe(emitInitial: true, { state.nowPlayingTrack }, onChange: { [weak self] track in
            self?.compactActivityDidChange(showingPanel: track?.isPlaying == true)
        }))

        // A timer starting or ending changes the closed island's size, like a track does.
        subscriptions.append(.observe(emitInitial: true, { state.focusTimer != nil }, onChange: { [weak self] isRunning in
            self?.compactActivityDidChange(showingPanel: isRunning)
        }))

        // An agent starting or ending work shows or hides the indicator next to the notch.
        subscriptions.append(.observe(
            emitInitial: true,
            { state.showsAIAgentsTab && state.aiAgents.contains { $0.isWorking } },
            onChange: { [weak self] isWorking in self?.compactActivityDidChange(showingPanel: isWorking) }
        ))

        apply(.page(state.page))

        // Observe drop shelf preview item state changes
        subscriptions.append(.observe(emitInitial: true, { state.previewItem }, onChange: { [weak self] item in
            guard let self = self else { return }
            if let item = item {
                IslandPreviewWindowController.shared.show(for: item, relativeTo: self.geometry)
            } else {
                IslandPreviewWindowController.shared.dismiss()
            }
        }))

        // Observe screen configuration changes (e.g., monitor plug/unplug, resolution change)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // The pointer is followed by a slow timer, and the system-wide monitors exist only while it is near the island
        // (`pollPointer`): a global monitor left on all the time has every mouse and scroll event sent to this process.
        // The local ones below only see events for Zenith's own windows, so they stay.
        self.localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            guard let self = self else { return event }
            self.onSignOfUse?()
            let mouseLoc = NSEvent.mouseLocation
            let idleInteractionRect = self.pointerInteractionRect
            if !idleInteractionRect.contains(mouseLoc) {
                self.mouseStateLock.lock()
                let ignoring = self.isIgnoringMouseEvents
                self.mouseStateLock.unlock()
                if ignoring {
                    return event
                }
            }
            self.handleMouseMoved(screenPoint: mouseLoc)
            return event
        }

        // Swipes on the island: up closes it, sideways changes track (the global half is in
        // `installGlobalMonitors`).
        self.localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.onSignOfUse?()
            self?.handleScroll(Self.scrollSample(from: event), screenPoint: NSEvent.mouseLocation)
            return event
        }

        // A click on the closed island opens it without waiting out the hover delay. The panel only takes clicks
        // while the pointer is on the island as drawn (`handleMouseMoved`), and this looks only at clicks that reached
        // the panel, so a click anywhere else (menu bar, windows underneath) is never seen here, let alone kept.
        self.localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self = self, let panel = self.panel, event.window === panel else { return event }
            self.onSignOfUse?()
            let point = panel.convertPoint(toScreen: event.locationInWindow)
            let opened = ZenithIslandState.shared.handleClick(pointerOnIsland: self.activeScreenRect.contains(point))
            return opened ? nil : event
        }

        handleMouseMoved(screenPoint: NSEvent.mouseLocation)
        pollPointer()

        // Media is watched only while the island shows it: the watcher is a process of its own.
        subscriptions.append(.observe(emitInitial: true, { IslandWidgetSettings.shared.showMedia }, onChange: { showsMedia in
            if showsMedia {
                NowPlayingService.shared.startMonitoring()
            } else {
                NowPlayingService.shared.stopMonitoring()
            }
        }))
        PowerSourceMonitorService.shared.startMonitoring()
        IslandWidgetsCoordinator.shared.start()

        // Step aside for a full-screen app. A Space change is reported as it starts, so look again once it has landed;
        // an app that covers the screen with its own window (a game) often does so a moment after it comes forward,
        // so look once more after that. There is no notification for a window growing, see `recheckCoverNearPointer`.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.updateFullscreenVisibility()
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    self?.updateFullscreenVisibility()
                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                    self?.updateFullscreenVisibility()
                }
            }
            fullscreenObservers.append(token)
        }
        subscriptions.append(.observe({ state.hidesInFullscreen }, onChange: { [weak self] _ in
            self?.updateFullscreenVisibility()
        }))
        updateFullscreenVisibility()
    }

    /// Called from inside the assignment: the new value is in `change`, the state still holds the old one.
    private func apply(_ change: ZenithIslandState.Change) {
        switch change {
        case let .presentation(isExpanded, hasActiveAlert, isDropTargeted):
            handleStateChange(isExpanded: isExpanded, hasActiveAlert: hasActiveAlert, isDropTargeted: isDropTargeted)
        case let .page(page):
            // Before the view draws the page: a page drawn in the small canvas would be cut off.
            growCanvas(for: page)
            // The new value is reported before it is stored; the rest reads the state.
            Task { @MainActor [weak self] in self?.handlePageChange(page) }
        }
    }

    private func compactActivityDidChange(showingPanel: Bool) {
        handleMouseMoved(screenPoint: NSEvent.mouseLocation)
        if showingPanel {
            panel?.orderFrontRegardless()
        }
    }

    /// Hides the island while the Space in front on its display belongs to a full-screen app, or while the frontmost
    /// app covers that display with a window of its own (menu-bar strip included).
    private func updateFullscreenVisibility() {
        guard let panel = panel else { return }
        let state = ZenithIslandState.shared
        let screen = NSScreen.screens.first { $0.frame == geometry.screenFrame }
        let display = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        var hide = false
        if state.hidesInFullscreen, let display {
            hide = FullscreenSpaceProbe.currentSpaceIsFullscreen(onDisplay: display)
                || FullscreenWindowProbe.frontmostAppCoversDisplay(display)
        }
        guard hide != state.isHiddenForFullscreen else { return }
        state.setHiddenForFullscreen(hide)
        panel.alphaValue = hide ? 0 : 1
        handleMouseMoved(screenPoint: NSEvent.mouseLocation)
    }

    /// Nothing follows the pointer while nobody can see the screen. A click anywhere is then the sign that someone is
    /// back (a missed "unlocked" would otherwise leave the island deaf); a mouse-down monitor costs nothing idle.
    func systemVisibilityChanged(_ isVisible: Bool) {
        if isVisible {
            removeWakeClickMonitor()
            pointerTimer.resume()
            pollPointer()
        } else {
            pointerTimer.suspend()
            removeGlobalMonitors()
            if panel != nil, wakeClickMonitor == nil {
                wakeClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                    Task { @MainActor [weak self] in self?.onSignOfUse?() }
                }
            }
        }
    }

    private func removeWakeClickMonitor() {
        if let monitor = wakeClickMonitor { NSEvent.removeMonitor(monitor) }
        wakeClickMonitor = nil
    }

    /// Where the pointer has to be for a mouse move to matter: around the closed island, or around the page while
    /// one is open (a page stays open with the pointer away, and must wake up when it comes back).
    /// Keeps the open island open while a context menu from it (a dock icon's Move Left, Remove from Dock…) shows,
    /// then gives the user a moment to see what the choice did before closing it if the pointer has left.
    private func observeContextMenus() {
        guard menuObservers.isEmpty else { return }
        let center = NotificationCenter.default
        menuObservers.append(center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let state = ZenithIslandState.shared
                if state.isExpanded, self.activeScreenRect.contains(NSEvent.mouseLocation) {
                    state.isShowingContextMenu = true
                }
            }
        })
        menuObservers.append(center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                let state = ZenithIslandState.shared
                guard state.isShowingContextMenu else { return }
                state.isShowingContextMenu = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self, state.isExpanded, state.page == nil,
                          !self.activeScreenRect.contains(NSEvent.mouseLocation) else { return }
                    state.onMouseLeave()
                }
            }
        })
    }

    var pointerInteractionRect: CGRect {
        mouseStateLock.lock()
        defer { mouseStateLock.unlock() }
        return pageInteractionRect ?? geometry.idleFrame.insetBy(dx: -30, dy: -30)
    }

    /// Evaluates cursor position to toggle mouse click passthrough.
    /// The island as it is drawn now, in screen coordinates: what the pointer can hover, click and swipe.
    var activeScreenRect: CGRect {
        let state = ZenithIslandState.shared
        switch IslandHitPolicy.drawnRegion(
            isExpanded: state.isExpanded, isDropTargeted: state.isDropTargeted,
            hasActiveAlert: state.activeAlert != nil, hasCompactActivity: state.hasCompactActivity
        ) {
        case .expanded: return geometry.expandedFrame(page: state.page, showsDock: state.showsToolsTab)
        case .alert: return geometry.alertFrame
        case .compactActivity: return geometry.compactActivityFrame(showsTimer: state.compactActivityUsesWideWings)
        case .idle: return geometry.idleFrame
        }
    }

    /// An app can take the whole display while it stays in front (a game switching to full screen), and nothing
    /// reports that. The pointer coming near the island is when it matters, so look then, at most twice a second;
    /// the move monitors call `handleMouseMoved` only near the island, so this costs nothing elsewhere.
    private func recheckCoverNearPointer(_ screenPoint: NSPoint) {
        guard ZenithIslandState.shared.hidesInFullscreen,
              geometry.idleFrame.insetBy(dx: -30, dy: -30).contains(screenPoint) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPointerCoverCheck >= 0.5 else { return }
        lastPointerCoverCheck = now
        updateFullscreenVisibility()
    }

    public func handleMouseMoved(screenPoint: NSPoint) {
        guard let panel = panel else { return }
        let state = ZenithIslandState.shared
        recheckCoverNearPointer(screenPoint)

        // Out of the way of a full-screen app: nothing to hover, and every click goes to that app.
        if state.isHiddenForFullscreen {
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            mouseStateLock.lock()
            isIgnoringMouseEvents = true
            mouseStateLock.unlock()
            return
        }

        // If the user is currently hovering or interacting with the floating preview card,
        // keep the island engaged and don't trigger mouse leave.
        if let previewFrame = IslandPreviewWindowController.shared.currentFrame, previewFrame.contains(screenPoint) {
            return
        }

        let isInside = activeScreenRect.contains(screenPoint)

        if isInside {
            // Inside active island area: enable mouse interaction
            if panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = false
            }
            mouseStateLock.lock()
            isIgnoringMouseEvents = false
            mouseStateLock.unlock()
            if state.isDraggingOut {
                // The shelf's own item is being dragged out: leave the island as it is.
            } else if isCarryingDrag && !state.isExpanded {
                // A file or text dragged from another app: no `mouseEntered` comes during a drag, so open now
                // (as a click does), whatever hover state an earlier close left behind.
                state.open()
            } else if !state.isHovered {
                state.onMouseEnter()
            }
        } else {
            // Outside: immediately pass 100% of clicks through to menubar icons & underlying windows
            if !panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = true
            }
            mouseStateLock.lock()
            isIgnoringMouseEvents = true
            mouseStateLock.unlock()
            state.pointerLeft()
            if state.isEligibleForHoverExpansion {
                state.onMouseLeave()
            }
        }
    }

    private func handleStateChange(isExpanded: Bool, hasActiveAlert: Bool, isDropTargeted: Bool) {
        let targetMode: DisplayMode
        if hasActiveAlert {
            targetMode = .alert
        } else if isExpanded || isDropTargeted {
            targetMode = .expanded
        } else {
            targetMode = .idle
        }

        updateDisplayMode(to: targetMode)
    }

    public func frame(for mode: DisplayMode) -> CGRect {
        switch mode {
        case .idle:
            return geometry.idleFrame
        case .alert:
            return geometry.alertFrame
        case .expanded:
            return geometry.expandedFrame
        }
    }

    private func updateDisplayMode(to newMode: DisplayMode) {
        guard let panel = panel else { return }

        collapseTask?.cancel()
        collapseTask = nil
        currentMode = newMode

        // Ensure canvas frame is permanently centered symmetrically around geom.notchRect.midX.
        // Maintaining a stable canvas frame prevents window origin jumps that cause left-skewed distortion on hover.
        // (While a page is open, or closing, the canvas is the page's: `handlePageChange` owns the frame then.)
        let targetFrame = geometry.canvasFrame(page: nil)
        if ZenithIslandState.shared.page == nil, canvasShrinkTask == nil, !panel.frame.equalTo(targetFrame) {
            panel.setFrame(targetFrame, display: false)
        }
        if newMode == .idle {
            IslandPreviewWindowController.shared.dismiss()
            let mouseLoc = NSEvent.mouseLocation
            if !geometry.idleFrame.contains(mouseLoc) {
                panel.ignoresMouseEvents = true
                mouseStateLock.lock()
                isIgnoringMouseEvents = true
                mouseStateLock.unlock()
            }
        }
        panel.orderFrontRegardless()
    }

    @objc private func screenParametersChanged() {
        self.geometry = ZenithIslandGeometry()
        if let panel = panel {
            let targetFrame = geometry.canvasFrame(page: ZenithIslandState.shared.page)
            panel.setFrame(targetFrame, display: false)
            if let hosted = panel.contentView as? ZenithIslandHostingView {
                hosted.rootView = ZenithDynamicIslandView(geometry: self.geometry)
            }
        }
    }

    /// Teardown dynamic island panel when quitting.
    public func teardown() {
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        pointerTimer.stop()
        removeGlobalMonitors()
        removeWakeClickMonitor()
        for monitor in [localScrollMonitor, localClickMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        localScrollMonitor = nil
        localClickMonitor = nil
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
        collapseTask?.cancel()
        collapseTask = nil
        canvasShrinkTask?.cancel()
        canvasShrinkTask = nil
        removePageMonitors()
        ZenithIslandState.shared.onChange = nil
        subscriptions.removeAll()
        fullscreenObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        fullscreenObservers.removeAll()
        NowPlayingService.shared.stopMonitoring()
        PowerSourceMonitorService.shared.stopMonitoring()
        IslandPreviewWindowController.shared.dismiss()
        panel?.close()
        panel = nil
    }

    // There is no deinit: this is a singleton, `teardown()` removes the monitors, and `isolated deinit` needs Swift 6.2.
}
