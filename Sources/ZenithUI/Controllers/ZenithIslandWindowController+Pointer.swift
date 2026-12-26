import AppKit
import ZenithCore

/// Following the pointer: the slow timer, the global monitors it installs near the island, and swipes.
extension ZenithIslandWindowController {
    nonisolated static func scrollSample(from event: NSEvent) -> IslandScrollGesture.Sample {
        IslandScrollInput.sample(
            deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
            phase: event.phase, momentumPhase: event.momentumPhase,
            isPrecise: event.hasPreciseScrollingDeltas, isInverted: event.isDirectionInvertedFromDevice,
            timestamp: event.timestamp
        )
    }

    func handleScroll(_ sample: IslandScrollGesture.Sample, screenPoint: NSPoint) {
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
    func pollPointer() {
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
    func installGlobalMonitors() -> Bool {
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

    func removeGlobalMonitors() {
        if let monitor = globalMouseMonitor { NSEvent.removeMonitor(monitor) }
        if let monitor = globalScrollMonitor { NSEvent.removeMonitor(monitor) }
        globalMouseMonitor = nil
        globalScrollMonitor = nil
    }
}
