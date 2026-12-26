import Foundation

extension DisplayBrightnessService {
    // MARK: Following the built-in display

    /// The display the others follow: the built-in one, when it is on and DisplayServices controls it.
    public var builtInSource: ControlledDisplay? {
        displays.first { $0.isBuiltIn && $0.backend == .appleNative && !$0.isProbing }
    }

    /// Whether `display` follows the built-in display while following is on.
    public func isFollowingBuiltIn(_ display: ControlledDisplay) -> Bool {
        !display.isBuiltIn && display.backend != .none && !display.isProbing
    }

    /// Turns following on or off (remembered across launches). Turning it on looks for the displays if that has not
    /// happened yet.
    public func setFollowsBuiltInDisplay(_ follows: Bool) {
        guard !isPreview, follows != followsBuiltInDisplay else { return }
        followsBuiltInDisplay = follows
        preferences.brightnessSyncEnabled = follows
        syncedAt = [:]
        if follows {
            if !hasLoaded { refresh() }
            startSyncLoop()
        } else {
            syncTask?.cancel()
            syncTask = nil
        }
    }

    /// At launch: starts following if it was on when Zenith last ran.
    public func startFollowingIfEnabled() {
        guard !isPreview, followsBuiltInDisplay else { return }
        if !hasLoaded { refresh() }
        startSyncLoop()
    }

    /// Forgets what the user taught for this display: it goes back to the straight line at once.
    public func resetSyncCurve(for id: UInt32) {
        guard let runtime = runtimes[id], !runtime.key.isEmpty else { return }
        preferences.setSyncCurve(BrightnessSyncCurve(), forDisplayKey: runtime.key)
        learnedDisplayIDs.remove(id)
        syncedAt[id] = nil
        if let source = builtInSource { applySourceBrightness(source.brightness, sourceID: source.id) }
    }

    /// Nothing is read while nobody can see the displays; on return one reading is taken at once.
    public func setSystemVisible(_ isVisible: Bool) {
        guard isVisible != isSystemVisible else { return }
        isSystemVisible = isVisible
        if !isVisible {
            syncTask?.cancel()
            syncTask = nil
        } else if followsBuiltInDisplay, !isPreview {
            startSyncLoop()
        }
    }

    /// Whether the loop is running.
    var isSyncLoopRunning: Bool { syncTask != nil }

    /// A built-in display to read and a display to set, or displays still being looked at, which may turn out to be.
    private var mayHaveSomethingToFollow: Bool {
        displays.contains(where: \.isProbing) || (builtInSource != nil && displays.contains(where: isFollowingBuiltIn))
    }

    /// Also called after every look at the displays: it ends itself when there is nothing to follow.
    func startSyncLoop() {
        guard syncTask == nil, syncInterval > 0, isSystemVisible else { return }
        let interval = syncInterval
        syncTask = Task { [weak self] in
            var stillTicks = 0
            while !Task.isCancelled {
                if let self, !self.mayHaveSomethingToFollow {
                    self.syncTask = nil
                    return
                }
                guard let moved = await self?.syncTick() else { return }
                stillTicks = moved ? 0 : stillTicks + 1
                try? await Task.sleep(for: .seconds(stillTicks >= 10 ? interval * 3 : interval))
            }
        }
    }

    /// Reads the built-in display's brightness and moves the external displays to match. Returns whether anything
    /// changed. Reads nothing without a built-in display or anything to follow it.
    @discardableResult
    func syncTick() async -> Bool {
        guard followsBuiltInDisplay, let source = builtInSource, let runtime = runtimes[source.id],
              displays.contains(where: isFollowingBuiltIn) else { return false }
        let native = native
        let id = source.id
        let value: Double? = await withCheckedContinuation { continuation in
            runtime.queue.async { continuation.resume(returning: native.brightness(of: id)) }
        }
        guard let value, followsBuiltInDisplay else { return false }
        return applySourceBrightness(value, sourceID: id)
    }

    @discardableResult
    func applySourceBrightness(_ value: Double, sourceID: UInt32) -> Bool {
        var changed = false
        if let source = displays.first(where: { $0.id == sourceID }), abs(source.brightness - value) >= 0.004 {
            update(sourceID) { $0.brightness = value }
            changed = true
        }
        for display in displays where isFollowingBuiltIn(display) {
            guard let runtime = runtimes[display.id] else { continue }
            if let last = syncedAt[display.id], abs(last - value) < 0.004 { continue }
            syncedAt[display.id] = value
            let target = preferences.syncCurve(forDisplayKey: runtime.key).target(forSource: value)
            guard abs(target - display.brightness) >= 0.005 else { continue }
            write(target, to: display, runtime: runtime, isFinal: true)
            changed = true
        }
        return changed
    }
}
