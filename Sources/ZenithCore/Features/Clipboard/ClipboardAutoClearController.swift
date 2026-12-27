import Foundation
import AppKit

// MARK: - Seams

/// Reports that the screen locked or the Mac is going to sleep. The app uses `SystemSessionLockObserver`; tests use
/// `MockSessionLockEventSource` and trigger it themselves.
@MainActor
public protocol SessionLockEventSource: AnyObject {
    func start(_ handler: @escaping @MainActor @Sendable () -> Void)
    func stop()
}

/// The lock and the Mac going to sleep, out of the session events.
@MainActor
public final class SystemSessionLockObserver: SessionLockEventSource {
    private let events: SystemSessionEventSource

    public init(events: SystemSessionEventSource = SystemSessionEventObserver()) {
        self.events = events
    }

    public func start(_ handler: @escaping @MainActor @Sendable () -> Void) {
        events.start { event in
            if event == .screenLocked || event == .willSleep { handler() }
        }
    }

    public func stop() {
        events.stop()
    }
}

// MARK: - Auto-clear

/// Empties the system clipboard a while after a copy, and when the screen locks or the Mac sleeps, as
/// `ClipboardPrivacySettings` says. It never clears something copied after the copy it was waiting on: the
/// pasteboard's change count must still be the one it saw, or that of Zenith putting the same copy back after a
/// snippet. The history is left as it is.
@MainActor
public final class ClipboardAutoClearController {
    public static let shared = ClipboardAutoClearController(
        settings: .shared,
        pasteboard: PasteboardMonitor.shared,
        scheduler: MainQueueScheduler(),
        lockEvents: SystemSessionLockObserver()
    )

    private let settings: ClipboardPrivacySettings
    private let pasteboard: PasteboardServiceProtocol
    private let scheduler: DelayScheduling
    private let lockEvents: SessionLockEventSource

    private var pending: ScheduledAction?
    /// The change count the pending clear waits on.
    public private(set) var pendingChangeCount: Int?
    /// The change count right after Zenith last emptied the clipboard.
    public private(set) var lastClearedChangeCount: Int?
    private var isStarted = false

    public init(
        settings: ClipboardPrivacySettings,
        pasteboard: PasteboardServiceProtocol,
        scheduler: DelayScheduling,
        lockEvents: SessionLockEventSource
    ) {
        self.settings = settings
        self.pasteboard = pasteboard
        self.scheduler = scheduler
        self.lockEvents = lockEvents
    }

    /// Starts listening for lock and sleep, and for new copies on `monitor`.
    public func start(observing monitor: PasteboardMonitor? = nil) {
        monitor?.changeObserver = { [weak self] count in
            self?.noteChange(changeCount: count)
        }
        monitor?.ownWriteObserver = { [weak self] count in
            self?.noteOwnRewrite(changeCount: count)
        }
        guard !isStarted else { return }
        isStarted = true
        lockEvents.start { [weak self, weak monitor] in
            // A copy made since the last poll reaches the history before the clipboard is emptied.
            monitor?.checkForChanges()
            self?.handleLockOrSleep()
        }
    }

    public func stop(observing monitor: PasteboardMonitor? = nil) {
        monitor?.changeObserver = nil
        monitor?.ownWriteObserver = nil
        cancelPending()
        if isStarted {
            lockEvents.stop()
            isStarted = false
        }
    }

    /// The clipboard now holds something new (`changeCount`): wait the chosen time, then empty it if it still does.
    public func noteChange(changeCount: Int) {
        cancelPending()
        guard let delay = settings.autoClearDelay.seconds else { return }
        pendingChangeCount = changeCount
        pending = scheduler.schedule(after: delay) { [weak self] in
            self?.fire()
        }
    }

    /// Zenith rewrote the clipboard without copying anything: a snippet sits on it for a moment, then the user's copy
    /// is put back. A clear that is waiting goes on waiting for that content, until the same moment as before;
    /// otherwise using a snippet would leave a password on the clipboard for good.
    public func noteOwnRewrite(changeCount: Int) {
        guard pending != nil else { return }
        pendingChangeCount = changeCount
    }

    /// The screen locked or the Mac is going to sleep.
    public func handleLockOrSleep() {
        guard settings.clearOnLock else { return }
        cancelPending()
        // Already empty because of Zenith: clearing again would only bump the change count.
        if let cleared = lastClearedChangeCount, cleared == pasteboard.changeCount { return }
        clearNow()
    }

    private func fire() {
        let expected = pendingChangeCount
        pending = nil
        pendingChangeCount = nil
        // Turned off meanwhile, or something else was copied (or the clipboard was emptied) since.
        guard settings.autoClearDelay != .never, pasteboard.changeCount == expected else { return }
        clearNow()
    }

    private func clearNow() {
        pasteboard.clear()
        lastClearedChangeCount = pasteboard.changeCount
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
        pendingChangeCount = nil
    }
}
