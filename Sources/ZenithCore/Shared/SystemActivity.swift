import AppKit
import Foundation

/// Something that happened to the screen or the login session.
public enum SystemSessionEvent: Sendable, CaseIterable {
    case screenLocked, screenUnlocked
    case screensSlept, screensWoke
    case sessionResigned, sessionBecameActive
    case willSleep
}

/// Reports them. The app uses `SystemSessionEventObserver`; tests use `FakeSystemSessionEvents`.
@MainActor
public protocol SystemSessionEventSource: AnyObject {
    func start(_ handler: @escaping @MainActor @Sendable (SystemSessionEvent) -> Void)
    func stop()
}

/// The one place that registers for the lock, the sleeping displays and fast user switching.
@MainActor
public final class SystemSessionEventObserver: SystemSessionEventSource {
    private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    public init() {}

    public func start(_ handler: @escaping @MainActor @Sendable (SystemSessionEvent) -> Void) {
        stop()
        let distributed = DistributedNotificationCenter.default()
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [(NotificationCenter, Notification.Name, SystemSessionEvent)] = [
            (distributed, Notification.Name("com.apple.screenIsLocked"), .screenLocked),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), .screenUnlocked),
            (workspace, NSWorkspace.screensDidSleepNotification, .screensSlept),
            (workspace, NSWorkspace.screensDidWakeNotification, .screensWoke),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, .sessionResigned),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, .sessionBecameActive),
            (workspace, NSWorkspace.willSleepNotification, .willSleep)
        ]
        for (center, name, event) in names {
            tokens.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { handler(event) }
            }))
        }
    }

    public func stop() {
        for entry in tokens {
            entry.center.removeObserver(entry.token)
        }
        tokens.removeAll()
    }
}

/// Whether anyone can see the screen. Zenith stops polling while nobody can.
///
/// Any sign of use ends the invisible state, not only the event that matches the one that began it: a missed "unlocked"
/// must not leave Zenith asleep.
@MainActor
public final class SystemActivity {
    public private(set) var isVisible = true
    private let events: SystemSessionEventSource
    private var observers: [@MainActor (Bool) -> Void] = []

    public init(events: SystemSessionEventSource = SystemSessionEventObserver()) {
        self.events = events
    }

    public func start() {
        events.start { [weak self] event in self?.handle(event) }
    }

    public func stop() {
        events.stop()
    }

    /// Called at each change, inside the event that makes it.
    public func addObserver(_ observer: @escaping @MainActor (_ isVisible: Bool) -> Void) {
        observers.append(observer)
    }

    /// Someone is using the Mac: a shortcut was pressed or the pointer did something.
    public func noteUse() {
        setVisible(true)
    }

    private func handle(_ event: SystemSessionEvent) {
        switch event {
        case .screenLocked, .screensSlept, .sessionResigned: setVisible(false)
        case .screenUnlocked, .screensWoke, .sessionBecameActive: setVisible(true)
        // The displays sleep too, and say so.
        case .willSleep: break
        }
    }

    private func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        observers.forEach { $0(visible) }
    }
}
