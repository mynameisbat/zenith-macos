import Foundation
import Synchronization
import ZenithCore

/// A frontmost app that tests set by hand.
public final class MockFrontmostApplicationProvider: FrontmostApplicationProviding, Sendable {
    private let identifier: Mutex<String?>

    public init(bundleIdentifier: String? = nil) {
        self.identifier = Mutex(bundleIdentifier)
    }

    public var bundleIdentifier: String? {
        get { identifier.withLock { $0 } }
        set { identifier.withLock { $0 = newValue } }
    }

    public func frontmostBundleIdentifier() -> String? {
        bundleIdentifier
    }
}

/// A lock/sleep source that tests trigger themselves.
@MainActor
public final class MockSessionLockEventSource: SessionLockEventSource {
    private var handler: (@MainActor @Sendable () -> Void)?
    public private(set) var isStarted = false

    public init() {}

    public func start(_ handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
        isStarted = true
    }

    public func stop() {
        handler = nil
        isStarted = false
    }

    /// Acts as if the screen locked or the Mac is going to sleep.
    public func trigger() {
        handler?()
    }
}
