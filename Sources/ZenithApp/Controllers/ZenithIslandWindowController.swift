import AppKit
import SwiftUI
import Combine
import ObjectiveC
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

/// Drag-and-drop & mouse tracking container hosting the SwiftUI ZenithDynamicIslandView.
public final class ZenithIslandHostingView: NSHostingView<ZenithDynamicIslandView> {
    private var trackingArea: NSTrackingArea?

    public required init(rootView: ZenithDynamicIslandView) {
        super.init(rootView: rootView)
        self.wantsLayer = true
        self.layer?.masksToBounds = false
        self.layerContentsRedrawPolicy = .onSetNeedsDisplay
        self.layer?.contentsGravity = .top
        self.layerContentsPlacement = .top
        registerForDraggedTypes(IslandDrop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static var hasConfiguredFrameHitTest = false

    public static func enableFrameHitTestPassthrough(for frameView: NSView) {
        guard !hasConfiguredFrameHitTest else { return }
        hasConfiguredFrameHitTest = true
        let cls: AnyClass = type(of: frameView)
        guard let origMethod = class_getInstanceMethod(cls, #selector(NSView.hitTest(_:))) else { return }
        typealias HitTestIMP = @convention(c) (NSView, Selector, NSPoint) -> NSView?
        let origIMP = method_getImplementation(origMethod)
        let typedOrig = unsafeBitCast(origIMP, to: HitTestIMP.self)
        let newBlock: @convention(block) (NSView, NSPoint) -> NSView? = { (targetView: NSView, point: NSPoint) in
            guard targetView.window is ZenithIslandPanel, let cv = targetView.window?.contentView else {
                return typedOrig(targetView, #selector(NSView.hitTest(_:)), point)
            }
            return cv.hitTest(point)
        }
        method_setImplementation(origMethod, imp_implementationWithBlock(newBlock))
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let options: NSTrackingArea.Options = [
            .mouseEnteredAndExited,
            .mouseMoved,
            .activeAlways
        ]
        let area = NSTrackingArea(rect: bounds, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        self.trackingArea = area
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = superview != nil ? convert(point, from: superview) : point
        // Clicks should NEVER be intercepted or swallowed when the island is idle or displaying a transient alert.
        // Transient alerts and idle indicators are purely visual HUDs and must pass 100% of mouse clicks
        // directly through to underlying applications (Safari tabs, Finder, window titlebars, etc.).
        // Only allow hit testing when the island is actively expanded, has no active alert, AND is hovered (or drop targeted),
        // and strictly within the visible bounds.
        guard ZenithIslandState.shared.isExpanded,
              ZenithIslandState.shared.activeAlert == nil,
              ZenithIslandState.shared.isHovered || ZenithIslandState.shared.isDropTargeted,
              expandedHitRect.contains(localPoint) else {
            return nil
        }
        return super.hitTest(point)
    }

    /// The open island inside this view. The view is the whole canvas, which is larger than a tab and, for a moment
    /// after a page closes, larger than the island.
    private var expandedHitRect: NSRect {
        let state = ZenithIslandState.shared
        let size = ZenithIslandWindowController.shared.currentGeometry.expandedSize(page: state.page, showsDock: state.showsToolsTab)
        let x = (bounds.width - size.width) / 2
        let y = isFlipped ? 0 : (bounds.height - size.height)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private var idleHitRect: NSRect {
        let geom = ZenithIslandWindowController.shared.currentGeometry
        let idleW = geom.idleWidth
        let idleH = geom.hasNotch ? (geom.idleHeight + 6) : max(geom.idleHeight, 22)
        let x = (bounds.width - idleW) / 2
        let y = isFlipped ? 0 : (bounds.height - idleH)
        return NSRect(x: x, y: y, width: idleW, height: idleH)
    }

    private var alertHitRect: NSRect {
        let geom = ZenithIslandWindowController.shared.currentGeometry
        let alertW = geom.alertWidth
        let alertH = geom.effectiveAlertHeight
        let x = (bounds.width - alertW) / 2
        let y = isFlipped ? 0 : (bounds.height - alertH)
        return NSRect(x: x, y: y, width: alertW, height: alertH)
    }

    private var nowPlayingHitRect: NSRect {
        let geom = ZenithIslandWindowController.shared.currentGeometry
        let w = ZenithIslandState.shared.compactActivityUsesWideWings ? geom.timerIdleWidth : geom.nowPlayingIdleWidth
        let h = geom.nowPlayingIdleHeight
        let x = (bounds.width - w) / 2
        let y = isFlipped ? 0 : (bounds.height - h)
        return NSRect(x: x, y: y, width: w, height: h)
    }

    /// Hit target for cursor hover detection. Transient alerts must never expand the drop shelf on hover.
    private var currentHoverHitRect: NSRect {
        if ZenithIslandState.shared.isExpanded || ZenithIslandState.shared.isDropTargeted {
            return expandedHitRect
        } else if ZenithIslandState.shared.hasCompactActivity {
            return nowPlayingHitRect
        } else {
            return idleHitRect
        }
    }

    /// Hit target for drag-and-drop operations, allowing files dragged onto the notch or alert capsule to stage.
    private var currentDragHitRect: NSRect {
        if ZenithIslandState.shared.isExpanded || ZenithIslandState.shared.isDropTargeted {
            return expandedHitRect
        } else if ZenithIslandState.shared.activeAlert != nil {
            return alertHitRect
        } else {
            return idleHitRect
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        checkHover(with: event)
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        checkHover(with: event)
    }

    private func checkHover(with event: NSEvent) {
        let localPoint = convert(event.locationInWindow, from: nil)
        let activeRect = currentHoverHitRect
        if activeRect.contains(localPoint) {
            if !ZenithIslandState.shared.isHovered {
                ZenithIslandState.shared.onMouseEnter()
            }
        } else {
            if ZenithIslandState.shared.isEligibleForHoverExpansion {
                ZenithIslandState.shared.onMouseLeave()
            }
        }
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if !ZenithIslandState.shared.isDropTargeted && !ZenithIslandState.shared.isDraggingOut {
            ZenithIslandState.shared.onMouseLeave()
        }
    }

    // MARK: - Drag and Drop Support (Drop Shelf)

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let localPoint = convert(sender.draggingLocation, from: nil)
        let activeRect = currentDragHitRect
        guard activeRect.contains(localPoint) else { return [] }
        ZenithIslandState.shared.isDropTargeted = true
        ZenithIslandState.shared.onMouseEnter()
        return .copy
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let localPoint = convert(sender.draggingLocation, from: nil)
        let activeRect = currentDragHitRect
        if activeRect.contains(localPoint) {
            if !ZenithIslandState.shared.isDropTargeted {
                ZenithIslandState.shared.isDropTargeted = true
                ZenithIslandState.shared.onMouseEnter()
            }
            return .copy
        } else {
            if ZenithIslandState.shared.isDropTargeted {
                ZenithIslandState.shared.isDropTargeted = false
                ZenithIslandState.shared.onMouseLeave()
            }
            return []
        }
    }

    public override func draggingExited(_ sender: NSDraggingInfo?) {
        ZenithIslandState.shared.isDropTargeted = false
        ZenithIslandState.shared.onMouseLeave()
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let onPhotoTarget = ZenithIslandState.shared.isDropTargeted &&
            PhotoShelfTarget.contains(sender.draggingLocation, window: window)
        ZenithIslandState.shared.isDropTargeted = false

        let addedCount: Int
        switch IslandDrop(sender.draggingPasteboard, onPhotoTarget: onPhotoTarget) {
        case .photos(let urls):
            ZenithIslandState.shared.close()
            PhotoCleanerWindowController.shared.drop(urls)
            return true
        case .links(let urls):
            for url in urls {
                ZenithIslandState.shared.addItem(name: url.lastPathComponent, fileURL: url)
            }
            addedCount = urls.count
        case .text(let string):
            let preview = string.count > 30 ? String(string.prefix(27)) + "..." : string
            ZenithIslandState.shared.addItem(name: preview, textContent: string)
            addedCount = 1
        case .promised(let promises):
            return receive(promises)
        case .pictures(let pictures):
            Task { Self.showAdded(await ZenithIslandState.shared.addPictures(pictures)) }
            return true
        case nil:
            return false
        }

        Self.showAdded(addedCount)
        return true
    }

    /// Has the app write the files it only promised. macOS allows this only while the drop is being performed. Each file
    /// joins the shelf once it has been written.
    ///
    /// macOS calls the reader on the queue, not on the main thread. `@Sendable` says so: without it the closure belongs to
    /// the main actor, as this view does, and Zenith would crash there.
    private func receive(_ promises: [NSFilePromiseReceiver]) -> Bool {
        guard let folder = try? ShelfFileStore.shared.makeFolder() else {
            Self.showAdded(0)
            return false
        }
        for promise in promises {
            promise.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: Self.promiseQueue) { @Sendable file, error in
                if error == nil { ShelfFileStore.shared.noteArrival(of: file) }
                Task { @MainActor in
                    guard error == nil else { return Self.showAdded(0) }
                    let island = ZenithIslandState.shared
                    island.addItem(name: file.lastPathComponent, fileURL: file)
                    Self.showAdded(island.droppedItems.count { $0.fileURL?.deletingLastPathComponent().path == folder.path })
                }
            }
        }
        return true
    }

    /// (Not the main queue: a large file would hold up the app while it is written.)
    private static let promiseQueue = OperationQueue()

    private static func showAdded(_ count: Int) {
        if count > 0 {
            ToastHUDController.shared.show(message: "Added to Drop Shelf (\(count))", icon: "tray.and.arrow.down.fill")
        } else {
            ToastHUDController.shared.show(message: "Could not add it to the shelf", icon: "exclamationmark.triangle.fill")
        }
    }
}

/// Orchestrates the Zenith Dynamic Island lifecycle, frame updates, and screen changes.
@MainActor
public final class ZenithIslandWindowController: NSObject {
    public static let shared = ZenithIslandWindowController()

    public enum DisplayMode: Equatable {
        case idle
        case alert
        case expanded
    }

    private var panel: ZenithIslandPanel?
    private(set) public var geometry: ZenithIslandGeometry
    public var currentGeometry: ZenithIslandGeometry { geometry }
    private(set) public var currentMode: DisplayMode = .idle

    private var cancellables = Set<AnyCancellable>()
    private var collapseTask: Task<Void, Never>?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var globalScrollMonitor: Any?
    private var fullscreenObservers: [NSObjectProtocol] = []
    private var menuObservers: [NSObjectProtocol] = []
    private var localScrollMonitor: Any?
    private var localClickMonitor: Any?
    /// Installed only while a page is open: a click anywhere else, or Escape, closes it.
    private var pageOutsideClickMonitor: Any?
    private var pageKeyMonitor: Any?
    private var canvasShrinkTask: Task<Void, Never>?
    /// The open page's frame with a margin, kept under `mouseStateLock` for the mouse monitors.
    private var pageInteractionRect: CGRect?
    private var lastPointerCoverCheck: TimeInterval = 0
    private var pointerWatch = IslandPointerWatch()
    private var fileDragWatch = IslandFileDragWatch()
    /// A drag carrying a file or text is in progress (`IslandFileDragWatch`), as of the last pointer poll.
    private var isCarryingDrag = false
    private var pointerTimer: Timer?
    private var scrollGesture = IslandScrollGesture()
    private let mouseStateLock = NSLock()
    private var isIgnoringMouseEvents: Bool = true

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

        // Observe island state expansion, alerts, and drop shelf interactions
        Publishers.CombineLatest3(
            ZenithIslandState.shared.$isExpanded,
            ZenithIslandState.shared.$activeAlert,
            ZenithIslandState.shared.$isDropTargeted
        )
        .removeDuplicates { prev, curr in
            prev.0 == curr.0 && prev.1 == curr.1 && prev.2 == curr.2
        }
        .sink { [weak self] isExpanded, activeAlert, isDropTargeted in
            self?.handleStateChange(
                isExpanded: isExpanded,
                hasActiveAlert: activeAlert != nil,
                isDropTargeted: isDropTargeted
            )
        }
        .store(in: &cancellables)

        // Observe Now Playing track changes to ensure island panel orders front and hit targets update
        ZenithIslandState.shared.$nowPlayingTrack
            .removeDuplicates()
            .sink { [weak self] track in
                guard let self = self else { return }
                self.handleMouseMoved(screenPoint: NSEvent.mouseLocation)
                if track?.isPlaying == true {
                    self.panel?.orderFrontRegardless()
                }
            }
            .store(in: &cancellables)

        // A timer starting or ending changes the closed island's size, like a track does.
        ZenithIslandState.shared.$focusTimer
            .map { $0 != nil }
            .removeDuplicates()
            .sink { [weak self] isRunning in
                guard let self = self else { return }
                self.handleMouseMoved(screenPoint: NSEvent.mouseLocation)
                if isRunning {
                    self.panel?.orderFrontRegardless()
                }
            }
            .store(in: &cancellables)

        // An agent starting or ending work shows or hides the indicator next to the notch.
        ZenithIslandState.shared.$aiAgents
            .combineLatest(ZenithIslandState.shared.$showsAIAgentsTab)
            .map { agents, isOn in isOn && agents.contains { $0.isWorking } }
            .removeDuplicates()
            .sink { [weak self] isWorking in
                guard let self = self else { return }
                self.handleMouseMoved(screenPoint: NSEvent.mouseLocation)
                if isWorking {
                    self.panel?.orderFrontRegardless()
                }
            }
            .store(in: &cancellables)

        // A page opening or closing: the canvas grows before the island does and shrinks after it has, the panel
        // takes the keyboard for the page's fields, and a click elsewhere closes the page.
        ZenithIslandState.shared.$page
            .removeDuplicates()
            .sink { [weak self] page in
                // Before the view draws the page: a page drawn in the small canvas would be cut off.
                self?.growCanvas(for: page)
                // The new value is published before it is stored; the rest reads the state.
                Task { @MainActor [weak self] in self?.handlePageChange(page) }
            }
            .store(in: &cancellables)

        // Observe drop shelf preview item state changes
        ZenithIslandState.shared.$previewItem
            .removeDuplicates()
            .sink { [weak self] item in
                guard let self = self else { return }
                if let item = item {
                    IslandPreviewWindowController.shared.show(for: item, relativeTo: self.geometry)
                } else {
                    IslandPreviewWindowController.shared.dismiss()
                }
            }
            .store(in: &cancellables)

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

        // Swipes on the island: down opens it, up closes it, sideways changes track (the global half is in
        // `installGlobalMonitors`).
        self.localScrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleScroll(Self.scrollSample(from: event), screenPoint: NSEvent.mouseLocation)
            return event
        }

        // A click on the closed island opens it without waiting out the hover delay. The panel only takes clicks
        // while the pointer is on the island as drawn (`handleMouseMoved`), and this looks only at clicks that reached
        // the panel, so a click anywhere else (menu bar, windows underneath) is never seen here, let alone kept.
        self.localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self = self, let panel = self.panel, event.window === panel else { return event }
            let point = panel.convertPoint(toScreen: event.locationInWindow)
            let opened = ZenithIslandState.shared.handleClick(pointerOnIsland: self.activeScreenRect.contains(point))
            return opened ? nil : event
        }

        handleMouseMoved(screenPoint: NSEvent.mouseLocation)
        pollPointer()

        // Start system media & battery monitoring for Dynamic Island
        NowPlayingService.shared.startMonitoring()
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
        ZenithIslandState.shared.$hidesInFullscreen
            .removeDuplicates()
            .sink { [weak self] _ in
                // The new value is published before it is stored.
                Task { @MainActor [weak self] in self?.updateFullscreenVisibility() }
            }
            .store(in: &cancellables)
        updateFullscreenVisibility()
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

    private func growCanvas(for page: IslandPage?) {
        guard let panel = panel, let page else { return }
        canvasShrinkTask?.cancel()
        canvasShrinkTask = nil
        let frame = geometry.canvasFrame(page: page)
        if !panel.frame.equalTo(frame) { panel.setFrame(frame, display: true) }
        mouseStateLock.lock()
        pageInteractionRect = frame.insetBy(dx: -30, dy: -30)
        mouseStateLock.unlock()
    }

    private func handlePageChange(_ page: IslandPage?) {
        guard let panel = panel else { return }

        if page != nil {
            panel.orderFrontRegardless()
            panel.makeKey()
            installPageMonitors()
        } else {
            removePageMonitors()
            mouseStateLock.lock()
            pageInteractionRect = nil
            mouseStateLock.unlock()
            // Let the closing morph finish inside the large canvas, then give the screen back.
            canvasShrinkTask?.cancel()
            canvasShrinkTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard let self = self, !Task.isCancelled else { return }
                self.canvasShrinkTask = nil
                guard ZenithIslandState.shared.page == nil, let panel = self.panel else { return }
                let frame = self.geometry.canvasFrame(page: nil)
                if !panel.frame.equalTo(frame) { panel.setFrame(frame, display: true) }
            }
        }
        handleMouseMoved(screenPoint: NSEvent.mouseLocation)
        // The window has just changed size, and with it the zone in which the pointer is followed event by event.
        pollPointer()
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

    private var pointerInteractionRect: CGRect {
        mouseStateLock.lock()
        defer { mouseStateLock.unlock() }
        return pageInteractionRect ?? geometry.idleFrame.insetBy(dx: -30, dy: -30)
    }

    private func installPageMonitors() {
        if pageOutsideClickMonitor == nil {
            // Only clicks that go to other apps arrive here, so a confirmation Zenith itself shows does not close
            // the page it was asked from.
            pageOutsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                let location = NSEvent.mouseLocation
                Task { @MainActor [weak self] in
                    guard let self = self, ZenithIslandState.shared.page != nil,
                          !self.activeScreenRect.contains(location) else { return }
                    ZenithIslandState.shared.close()
                }
            }
        }
        if pageKeyMonitor == nil {
            pageKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self, event.window === self.panel, event.keyCode == 53,
                      ZenithIslandState.shared.page != nil else { return event }
                // Escape belongs to a text being composed (Chinese, Japanese, Korean input) before it closes the page.
                if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }
                ZenithIslandState.shared.close()
                return nil
            }
        }
    }

    private func removePageMonitors() {
        for monitor in [pageOutsideClickMonitor, pageKeyMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        pageOutsideClickMonitor = nil
        pageKeyMonitor = nil
    }

    /// Evaluates cursor position to toggle mouse click passthrough.
    /// The island as it is drawn now, in screen coordinates: what the pointer can hover, click and swipe.
    private var activeScreenRect: CGRect {
        let state = ZenithIslandState.shared
        if state.isExpanded || state.isDropTargeted {
            return geometry.expandedFrame(page: state.page, showsDock: state.showsToolsTab)
        } else if state.activeAlert != nil {
            return geometry.alertFrame
        } else if state.hasCompactActivity {
            return geometry.compactActivityFrame(showsTimer: state.compactActivityUsesWideWings)
        } else {
            return geometry.idleFrame
        }
    }

    /// Distances in the direction the fingers moved, whatever the "natural scrolling" setting is.
    nonisolated private static func scrollSample(from event: NSEvent) -> IslandScrollGesture.Sample {
        let phase: IslandScrollGesture.Phase
        if !event.momentumPhase.isEmpty {
            phase = .momentum
        } else if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            phase = .began
        } else if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            phase = .ended
        } else if event.phase.contains(.changed) {
            phase = .changed
        } else {
            phase = .none
        }
        // A wheel reports lines, a trackpad points.
        let scale = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
        let direction = event.isDirectionInvertedFromDevice ? 1.0 : -1.0
        return IslandScrollGesture.Sample(
            fingersRight: Double(event.scrollingDeltaX) * scale * direction,
            fingersDown: Double(event.scrollingDeltaY) * scale * direction,
            phase: phase,
            timestamp: event.timestamp
        )
    }

    private func handleScroll(_ sample: IslandScrollGesture.Sample, screenPoint: NSPoint) {
        let state = ZenithIslandState.shared
        // A page scrolls its own lists: a swipe there is not a gesture on the island.
        guard state.isEnabled, state.allowsScrollGestures, !state.isHiddenForFullscreen, panel != nil,
              state.activeAlert == nil, state.page == nil, activeScreenRect.contains(screenPoint) else { return }

        // Sideways belongs to the shelf when it is showing: its items scroll that way.
        let showsPlayer = !state.isExpanded || state.activeTab == .nowPlaying
        let allowsTrackChange = state.nowPlayingTrack != nil && showsPlayer
        guard let action = scrollGesture.handle(sample, isExpanded: state.isExpanded, allowsTrackChange: allowsTrackChange) else {
            return
        }
        switch action {
        case .open:
            state.open()
        case .close:
            state.close()
        case .nextTrack:
            guard state.nowPlayingTrack?.canSkipNext == true else { return }
            NowPlayingService.shared.nextTrack()
        case .previousTrack:
            guard state.nowPlayingTrack?.canSkipPrevious == true else { return }
            NowPlayingService.shared.previousTrack()
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    // MARK: - Pointer watch

    /// Reads where the pointer is (no event involved) and keeps the global monitors only while it is near the island
    /// or the island is taking mouse events. See `IslandPointerWatch` for why.
    private func pollPointer() {
        guard panel != nil else { return }
        let location = NSEvent.mouseLocation
        isCarryingDrag = fileDragWatch.sample(buttonsDown: NSEvent.pressedMouseButtons != 0) {
            NSPasteboard(name: .drag).changeCount
        }
        mouseStateLock.lock()
        let takingEvents = !isIgnoringMouseEvents
        mouseStateLock.unlock()
        let decision = pointerWatch.sample(
            location: location,
            // Around the window as it is now: the island with its dock, or the page it has grown into. A page stays
            // open with the pointer away, and this is what brings the monitors back when the pointer returns to it.
            zone: IslandPointerWatch.zone(around: panel?.frame ?? geometry.canvasFrame(page: nil)),
            isEngaged: takingEvents || IslandPreviewWindowController.shared.currentFrame != nil,
            now: ProcessInfo.processInfo.systemUptime
        )
        if decision.wantsEventMonitors {
            let justInstalled = installGlobalMonitors()
            if justInstalled || decision.moved { handleMouseMoved(screenPoint: location) }
        } else if globalMouseMonitor != nil {
            removeGlobalMonitors()
            // The pointer left between two readings: tell the island, or hover state from the time it was on it
            // (`isHovered`, the suppression after a close) stays behind and a dragged file can no longer open it.
            handleMouseMoved(screenPoint: location)
        }
        schedulePointerPoll(every: decision.nextInterval)
    }

    private func schedulePointerPoll(every interval: TimeInterval) {
        if let timer = pointerTimer, timer.isValid, timer.timeInterval == interval { return }
        pointerTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPointer() }
        }
        timer.tolerance = interval * 0.3
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    /// Returns true if the monitors were not there before.
    @discardableResult
    private func installGlobalMonitors() -> Bool {
        guard globalMouseMonitor == nil else { return false }
        // Makes the window transparent to clicks (ignoresMouseEvents = true) whenever the pointer is outside the
        // visible island, so clicks reach nearby menu bar icons and the windows underneath.
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            guard let self = self else { return }
            let mouseLoc = NSEvent.mouseLocation
            // Fast-path guard: if cursor is outside the dynamic island interactive region
            // and the panel is already ignoring mouse events while idle, skip scheduling
            // an asynchronous Task on @MainActor.
            // (`pointerInteractionRect` is the open page's frame while there is one: a page the pointer has left
            // must take mouse events again when the pointer comes back.)
            let idleInteractionRect = self.pointerInteractionRect
            if !idleInteractionRect.contains(mouseLoc) {
                self.mouseStateLock.lock()
                let ignoring = self.isIgnoringMouseEvents
                self.mouseStateLock.unlock()
                if ignoring {
                    return
                }
            }
            Task { @MainActor [weak self] in
                self?.handleMouseMoved(screenPoint: mouseLoc)
            }
        }
        // Scroll events reach a global monitor without any permission, and reading them does not take them from the
        // app under the pointer.
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let sample = Self.scrollSample(from: event)
            let mouseLoc = NSEvent.mouseLocation
            Task { @MainActor [weak self] in
                self?.handleScroll(sample, screenPoint: mouseLoc)
            }
        }
        return true
    }

    private func removeGlobalMonitors() {
        if let monitor = globalMouseMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = globalScrollMonitor { NSEvent.removeMonitor(monitor) }
        globalMouseMonitor = nil
        globalScrollMonitor = nil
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
        pointerTimer?.invalidate()
        pointerTimer = nil
        removeGlobalMonitors()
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
        cancellables.removeAll()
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
