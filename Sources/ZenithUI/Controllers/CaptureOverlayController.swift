import AppKit
import SwiftUI
import ZenithCore
import ZenithFoundation

/// What the selector is choosing for.
public enum CaptureSelectionPurpose: Equatable {
    case screenshot
    /// The bar at the bottom picks Entire Screen, Window (click one) or Selection (drag); Return is the whole screen.
    case recording
    /// Drag for an area.
    case scrolling
}

/// What the user chose in the selector (for recording and scrolling capture).
public enum CaptureSelection {
    /// An area in global AppKit coordinates, on `screen`.
    case region(CGRect, screen: NSScreen)
    case window(OnScreenWindowInfo, screen: NSScreen)
    case display(NSScreen)
}

/// Main orchestrator managing full-screen capture overlays, marquee drag interaction, and loupe magnifier.
@MainActor
public final class CaptureOverlayController: NSObject {
    public static let shared = CaptureOverlayController()

    // Injected Services
    private let screenCaptureService: ScreenCaptureServiceProtocol
    private let soundService: SoundServiceProtocol?

    // UI Elements
    private var overlayPanels: [CaptureOverlayPanel] = []
    private var overlayViews: [SelectionMarqueeView] = []
    private var localKeyMonitor: Any?
    private var localMouseMonitor: Any?
    private var isCrosshairCursorPushed: Bool = false

    // State
    private let marqueeEngine = MarqueeSelectionEngine()
    private var activeCompletion: ((CGImage?) -> Void)?
    private var purpose: CaptureSelectionPurpose = .screenshot
    /// The area of the last area capture, in global AppKit coordinates (Pin Area pins the picture there).
    public private(set) var lastAreaCaptureRect: CGRect?
    private var selectionCompletion: ((CaptureSelection?) -> Void)?
    /// On-screen windows when the selector opened, front to back (recording picks one by clicking).
    private var windowCandidates: [OnScreenWindowInfo] = []
    private var hoveredWindow: OnScreenWindowInfo?
    /// The Entire Screen / Window / Selection bar while choosing what to record.
    private var pickerModel: RecordingPickerModel?
    private var pickerHost: NSHostingView<RecordingPickerBar>?
    private var cachedScreenImages: [CGDirectDisplayID: CGImage] = [:]
    private var cachedScreenImage: CGImage? {
        get { cachedScreenImages[CGMainDisplayID()] ?? cachedScreenImages.values.first }
        set {
            if let val = newValue {
                cachedScreenImages[CGMainDisplayID()] = val
            } else {
                cachedScreenImages.removeAll()
            }
        }
    }
    private var currentZoomFactor: LoupeZoomFactor = .zoom4x

    public var currentState: MarqueeState {
        marqueeEngine.state
    }

    public var isOverlayActive: Bool {
        !overlayPanels.isEmpty && currentState != .dismissed
    }

    public init(
        screenCaptureService: ScreenCaptureServiceProtocol = ScreenCaptureManager.live,
        soundService: SoundServiceProtocol? = AudioFeedbackManager.shared
    ) {
        self.screenCaptureService = screenCaptureService
        self.soundService = soundService
        super.init()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    // MARK: - Public Entry Points

    /// Starts interactive area capture overlay across all screens.
    public func startAreaCapture(completion: ((CGImage?) -> Void)? = nil) {
        guard !isOverlayActive else {
            completion?(nil)
            return
        }

        // Screen recording permission pre-check
        guard screenCaptureService.hasScreenRecordingPermission else {
            _ = SystemPermissions.requestScreenRecordingPermission()
            ToastHUDController.shared.show(message: "Permission Required: Screen Recording", icon: "lock.shield")
            completion?(nil)
            return
        }

        self.activeCompletion = completion
        self.purpose = .screenshot
        self.selectionCompletion = nil
        presentOverlay(hint: nil)
    }

    /// Opens the selector for a recording or a scrolling capture: it hands back what was chosen instead of a picture.
    public func startSelection(purpose: CaptureSelectionPurpose, completion: @escaping (CaptureSelection?) -> Void) {
        guard !isOverlayActive else {
            completion(nil)
            return
        }
        guard screenCaptureService.hasScreenRecordingPermission else {
            _ = SystemPermissions.requestScreenRecordingPermission()
            ToastHUDController.shared.show(message: "Permission Required: Screen Recording", icon: "lock.shield")
            completion(nil)
            return
        }
        self.activeCompletion = nil
        self.purpose = purpose
        self.selectionCompletion = completion
        hoveredWindow = nil
        windowCandidates = purpose == .recording ? Self.onScreenWindows() : []
        pickerModel = nil
        let hint: String
        switch purpose {
        case .recording:
            let model = RecordingPickerModel()
            model.onModeChange = { [weak self] mode in self?.recordingModeChanged(mode) }
            model.onEntireScreen = { [weak self] in self?.recordEntireScreen() }
            model.onCancel = { [weak self] in self?.cancelCapture() }
            pickerModel = model
            hint = model.mode.hint
        case .scrolling:
            hint = String(localized: "Drag over the content to capture while it scrolls. Esc cancels.")
        case .screenshot:
            hint = ""
        }
        presentOverlay(hint: hint)
        installPickerBar()
    }

    // MARK: - Recording bar

    /// Puts the bar at the bottom centre of the screen under the pointer.
    private func installPickerBar() {
        pickerHost?.removeFromSuperview()
        pickerHost = nil
        guard purpose == .recording, let model = pickerModel else { return }
        let mouse = NSEvent.mouseLocation
        let index = overlayPanels.firstIndex(where: { $0.frame.contains(mouse) }) ?? 0
        guard overlayViews.indices.contains(index) else { return }
        let view = overlayViews[index]
        let host = NSHostingView(rootView: RecordingPickerBar(model: model))
        let size = host.fittingSize
        host.frame = NSRect(x: (view.bounds.width - size.width) / 2, y: 64, width: size.width, height: size.height)
        host.autoresizingMask = [.minXMargin, .maxXMargin, .maxYMargin]
        view.addSubview(host)
        pickerHost = host
    }

    private func recordingModeChanged(_ mode: RecordingPickMode) {
        marqueeEngine.reset()
        hoveredWindow = nil
        broadcastSelectionRect(nil)
        for view in overlayViews {
            view.hintText = mode.hint
        }
        if mode == .window {
            outlineWindow(at: NSEvent.mouseLocation)
        }
    }

    /// Entire Screen on the bar: the screen the bar is on.
    private func recordEntireScreen() {
        let screen = pickerHost?.window?.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
        guard let screen else { return }
        finishSelection(.display(screen))
    }

    /// Outlines the window a click would record.
    private func outlineWindow(at point: CGPoint) {
        let hovered = window(atAppKitPoint: point)
        if hovered?.0 != hoveredWindow {
            hoveredWindow = hovered?.0
            broadcastSelectionRect(hovered?.1)
        }
    }

    private var isPickingWindow: Bool {
        purpose == .recording && pickerModel?.mode == .window
    }

    private func presentOverlay(hint: String?) {
        marqueeEngine.reset()

        // Cache full-screen image for instantaneous loupe sampling across all screens (HIGH-20)
        refreshCachedScreenImages()

        buildOverlayPanels()
        for view in overlayViews {
            view.hintText = hint
        }
        installMonitors()
        if !isCrosshairCursorPushed {
            NSCursor.crosshair.push()
            isCrosshairCursorPushed = true
        }

        for panel in overlayPanels {
            panel.orderFrontRegardless()
        }
        excludeOverlayPanelsFromCapture()

        NSApp.activate(ignoringOtherApps: true)

        // Focus the panel under current cursor
        let mouseLoc = NSEvent.mouseLocation
        if let targetPanel = overlayPanels.first(where: { $0.frame.contains(mouseLoc) }) {
            targetPanel.makeKey()
        }
    }

    /// Captures the full main display immediately without opening overlay.
    public func captureFullscreen(completion: ((CGImage?) -> Void)? = nil) {
        guard screenCaptureService.hasScreenRecordingPermission else {
            _ = SystemPermissions.requestScreenRecordingPermission()
            ToastHUDController.shared.show(message: "Permission Required: Screen Recording", icon: "lock.shield")
            completion?(nil)
            return
        }

        Task {
            do {
                // (ScreenCaptureManager plays the shutter sound itself; playing it here too sounded twice.)
                let image = try await screenCaptureService.captureMainDisplay()
                await MainActor.run {
                    completion?(image)
                }
            } catch {
                ErrorReporter.shared.report(error, operation: "Fullscreen capture", category: .capture, presentation: .logOnly)
                await MainActor.run {
                    completion?(nil)
                }
            }
        }
    }

    /// Immediately dismisses the overlay without capturing or playing sound.
    public func cancelCapture() {
        marqueeEngine.handleEscapeKey()
        teardownOverlays()
        let completion = activeCompletion
        activeCompletion = nil
        completion?(nil)
        let selection = selectionCompletion
        selectionCompletion = nil
        pickerModel = nil
        selection?(nil)
    }

    /// Return or Space while choosing what to record: the whole screen under the pointer.
    public func handleSelectionKey(_ event: NSEvent) -> Bool {
        guard purpose == .recording, selectionCompletion != nil else { return false }
        guard event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49 else { return false }  // Return, Enter, Space
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return false }
        finishSelection(.display(screen))
        return true
    }

    private func finishSelection(_ selection: CaptureSelection?) {
        for panel in overlayPanels {
            panel.orderOut(nil)
        }
        let completion = selectionCompletion
        selectionCompletion = nil
        pickerModel = nil
        teardownOverlays()
        completion?(selection)
    }

    /// Visible windows, front to back, from `CGWindowListCopyWindowInfo` (no permission needed for the bounds).
    private static func onScreenWindows() -> [OnScreenWindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return list.compactMap(OnScreenWindowInfo.init(dictionary:))
    }

    /// The window under an AppKit point, and its frame in AppKit coordinates.
    private func window(atAppKitPoint point: CGPoint) -> (OnScreenWindowInfo, CGRect)? {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let cgPoint = CGPoint(x: point.x, y: primaryHeight - point.y)
        guard let info = WindowPicker.window(at: cgPoint, in: windowCandidates, excludingPID: ProcessInfo.processInfo.processIdentifier) else {
            return nil
        }
        let b = info.bounds
        return (info, CGRect(x: b.minX, y: primaryHeight - b.maxY, width: b.width, height: b.height))
    }

    // MARK: - Panel Hierarchy Setup & Teardown

    private func buildOverlayPanels() {
        teardownOverlays()

        let screens = NSScreen.screens.isEmpty ? [NSScreen.main].compactMap { $0 } : NSScreen.screens
        for screen in screens {
            let panel = CaptureOverlayPanel(contentRect: screen.frame, screen: screen)
            panel.setFrame(screen.frame, display: true)

            let marqueeView = SelectionMarqueeView(frame: NSRect(origin: .zero, size: screen.frame.size))
            marqueeView.autoresizingMask = [.width, .height]
            panel.contentView = marqueeView

            overlayPanels.append(panel)
            overlayViews.append(marqueeView)
        }
    }

    private func teardownOverlays() {
        pickerHost?.removeFromSuperview()
        pickerHost = nil
        removeMonitors()
        if isCrosshairCursorPushed {
            NSCursor.pop()
            isCrosshairCursorPushed = false
        }

        for panel in overlayPanels {
            panel.orderOut(nil)
            panel.close()
        }
        overlayPanels.removeAll()
        overlayViews.removeAll()
        cachedScreenImage = nil
        ScreenCaptureExclusions.set([])
    }

    /// Keeps the dimmed overlay out of the screen images taken while it shows (the loupe samples them). A window has
    /// its number once it is on screen, so this runs after the panels are ordered in.
    private func excludeOverlayPanelsFromCapture() {
        ScreenCaptureExclusions.set(overlayPanels.compactMap { $0.windowNumber > 0 ? CGWindowID($0.windowNumber) : nil })
    }

    private func installMonitors() {
        removeMonitors()

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            if event.keyCode == 53 { // Escape
                self.cancelCapture()
                return nil
            }
            if event.charactersIgnoringModifiers == "z" || event.charactersIgnoringModifiers == "Z" {
                // Toggle loupe zoom between 4x and 8x
                self.currentZoomFactor = (self.currentZoomFactor == .zoom4x) ? .zoom8x : .zoom4x
                self.updateLoupeData(cursor: NSEvent.mouseLocation)
                return nil
            }
            return event
        }
    }

    private func removeMonitors() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
            localMouseMonitor = nil
        }
    }

    @objc private func handleScreenParametersChanged() {
        if isOverlayActive {
            buildOverlayPanels()
            for panel in overlayPanels {
                panel.orderFrontRegardless()
            }
            excludeOverlayPanelsFromCapture()
            for view in overlayViews {
                view.hintText = pickerModel?.mode.hint
            }
            installPickerBar()
            refreshCachedScreenImages()
        }
    }

    // MARK: - Event Dispatch from Overlay Views

    public func handleMouseDown(event: NSEvent) {
        if isPickingWindow { return }  // Window mode: a click picks, nothing is dragged
        let globalLocation = NSEvent.mouseLocation
        marqueeEngine.beginDrag(at: globalLocation)
        broadcastSelectionRect(marqueeEngine.normalizedRect)
    }

    public func handleMouseDragged(event: NSEvent) {
        if isPickingWindow { return }
        let globalLocation = NSEvent.mouseLocation
        marqueeEngine.updateDrag(to: globalLocation)
        hoveredWindow = nil
        broadcastSelectionRect(marqueeEngine.normalizedRect)
        broadcastCursorLocation(globalLocation)
        if purpose == .screenshot {
            updateLoupeData(cursor: globalLocation)
        }
    }

    public func handleMouseUp(event: NSEvent) {
        if selectionCompletion != nil {
            let mouse = NSEvent.mouseLocation
            if isPickingWindow {
                if let (info, _) = window(atAppKitPoint: mouse),
                   let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main {
                    finishSelection(.window(info, screen: screen))
                }
                return
            }
            let finalRect = marqueeEngine.endDrag(minimumDimension: 4.0)
            if let rect = finalRect {
                let center = CGPoint(x: rect.midX, y: rect.midY)
                if let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main {
                    finishSelection(.region(rect.intersection(screen.frame), screen: screen))
                }
            } else {
                broadcastSelectionRect(nil)
            }
            return
        }
        guard let finalRect = marqueeEngine.endDrag(minimumDimension: 4.0) else {
            // Drag was smaller than threshold; reset to idle
            broadcastSelectionRect(nil)
            return
        }

        // CRITICAL: Synchronously order out overlays BEFORE capture so overlay artifacts are never captured!
        for panel in overlayPanels {
            panel.orderOut(nil)
        }

        let completion = activeCompletion
        self.activeCompletion = nil
        lastAreaCaptureRect = finalRect
        teardownOverlays()

        Task {
            do {
                // 1. Identify target screen containing the selection
                let centerPoint = CGPoint(x: finalRect.midX, y: finalRect.midY)
                let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(centerPoint) })
                    ?? NSScreen.screens.first(where: { $0.frame.intersects(finalRect) })
                    ?? NSScreen.main
                    ?? NSScreen.screens.first

                // 2. Resolve display ID
                let displayID = resolveDisplayID(for: targetScreen)

                // 3. Determine primary display height and translate to display-local CoreGraphics coordinates
                let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
                let targetFrame = targetScreen?.frame ?? CGRect(x: 0, y: 0, width: 1920, height: primaryHeight)
                let localCGRect = CoordinateTranslationService.appKitToDisplayLocalCoreGraphics(
                    rect: finalRect,
                    displayFrame: targetFrame,
                    primaryScreenHeight: primaryHeight
                )

                let captured = try await screenCaptureService.captureDisplayRegion(
                    localCGRect,
                    displayID: displayID
                )
                await MainActor.run {
                    completion?(captured)
                }
            } catch {
                ErrorReporter.shared.report(error, operation: "Area capture", category: .capture, presentation: .logOnly)
                await MainActor.run {
                    completion?(nil)
                }
            }
        }
    }

    public func handleMouseMoved(event: NSEvent) {
        let globalLocation = NSEvent.mouseLocation
        broadcastCursorLocation(globalLocation)
        if purpose == .recording {
            if isPickingWindow { outlineWindow(at: globalLocation) }  // Selection mode: nothing until a drag
            return
        }
        updateLoupeData(cursor: globalLocation)
    }

    // MARK: - Broadcast Helpers

    private func broadcastSelectionRect(_ rect: CGRect?) {
        for view in overlayViews {
            view.currentSelectionRect = rect
        }
    }

    private func broadcastCursorLocation(_ location: CGPoint) {
        for view in overlayViews {
            view.cursorLocation = location
        }
    }

    private func updateLoupeData(cursor: CGPoint) {
        autoreleasepool {
            let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main
            guard let screen = targetScreen else { return }
            let displayID = resolveDisplayID(for: screen)

            guard let image = cachedScreenImages[displayID] ?? cachedScreenImages[CGMainDisplayID()] ?? cachedScreenImages.values.first else {
                return
            }

            let screenFrame = screen.frame
            let scale = screen.backingScaleFactor > 0 ? screen.backingScaleFactor : (CGFloat(image.width) / max(1, screenFrame.width))

            let pixelPoint = CoordinateTranslationService.cursorToPhysicalPixels(
                cursor: cursor,
                screenFrame: screenFrame,
                scale: scale
            )

            let grid = LoupePixelSampler.sampleGrid(in: image, center: pixelPoint, zoomFactor: currentZoomFactor)
            let half = currentZoomFactor.sourceGridDimension / 2
            let centerColor = (grid.indices.contains(half) && grid[half].indices.contains(half)) ? grid[half][half] : LoupePixelSampler.samplePixel(in: image, at: pixelPoint)

            for view in overlayViews {
                view.loupeData = (grid: grid, centerColor: centerColor, zoom: currentZoomFactor)
            }
        }
    }

    private func refreshCachedScreenImages() {
        Task {
            let screens = NSScreen.screens.isEmpty ? [NSScreen.main].compactMap { $0 } : NSScreen.screens
            for screen in screens {
                let did = self.resolveDisplayID(for: screen)
                do {
                    let img = try await self.screenCaptureService.captureDisplay(displayID: did)
                    if self.isOverlayActive {
                        self.cachedScreenImages[did] = img
                    }
                } catch {
                    // Fallback to main display if per-display capture fails
                }
            }
            if self.cachedScreenImages.isEmpty {
                if let mainImg = try? await self.screenCaptureService.captureMainDisplay(), self.isOverlayActive {
                    self.cachedScreenImages[CGMainDisplayID()] = mainImg
                }
            }
        }
    }

    private func resolveDisplayID(for screen: NSScreen?) -> CGDirectDisplayID {
        guard let screen = screen else { return CGMainDisplayID() }
        if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return CGDirectDisplayID(screenNumber.uint32Value)
        }
        return CGMainDisplayID()
    }
}
