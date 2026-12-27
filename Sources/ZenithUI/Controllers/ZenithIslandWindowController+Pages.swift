import AppKit
import ZenithCore

/// The page: the canvas that grows to it and shrinks back, and the ways out that exist only while it is open.
extension ZenithIslandWindowController {
    func growCanvas(for page: IslandPage?) {
        guard let panel = panel, let page else { return }
        canvasShrinkTask?.cancel()
        canvasShrinkTask = nil
        let frame = geometry.canvasFrame(page: page)
        if !panel.frame.equalTo(frame) { panel.setFrame(frame, display: true) }
        mouseStateLock.lock()
        pageInteractionRect = frame.insetBy(dx: -30, dy: -30)
        mouseStateLock.unlock()
    }

    func handlePageChange(_ page: IslandPage?) {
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

    func installPageMonitors() {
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

    func removePageMonitors() {
        for monitor in [pageOutsideClickMonitor, pageKeyMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(monitor)
        }
        pageOutsideClickMonitor = nil
        pageKeyMonitor = nil
    }
}
