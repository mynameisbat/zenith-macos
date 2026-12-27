import AppKit
import SwiftUI
import ObjectiveC
import ZenithCore
import ZenithFoundation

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
        let state = ZenithIslandState.shared
        guard IslandHitPolicy.takesClicks(
            isExpanded: state.isExpanded, hasActiveAlert: state.activeAlert != nil,
            isHovered: state.isHovered, isDropTargeted: state.isDropTargeted
        ), expandedHitRect.contains(localPoint) else {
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

    /// Hit target for cursor hover detection.
    private var currentHoverHitRect: NSRect {
        let state = ZenithIslandState.shared
        return hitRect(IslandHitPolicy.hoverRegion(
            isExpanded: state.isExpanded, isDropTargeted: state.isDropTargeted,
            hasCompactActivity: state.hasCompactActivity
        ))
    }

    /// Hit target for drag-and-drop operations, allowing files dragged onto the notch or alert capsule to stage.
    private var currentDragHitRect: NSRect {
        let state = ZenithIslandState.shared
        return hitRect(IslandHitPolicy.dragRegion(
            isExpanded: state.isExpanded, isDropTargeted: state.isDropTargeted,
            hasActiveAlert: state.activeAlert != nil
        ))
    }

    private func hitRect(_ region: IslandHitPolicy.Region) -> NSRect {
        switch region {
        case .expanded: return expandedHitRect
        case .alert: return alertHitRect
        case .compactActivity: return nowPlayingHitRect
        case .idle: return idleHitRect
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
        let folder: URL
        do {
            folder = try ShelfFileStore.shared.makeFolder()
        } catch {
            ErrorReporter.shared.report(error, operation: "make a shelf folder", category: .island, presentation: .logOnly)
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
