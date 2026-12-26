import ZenithCore

/// Screen and session events that tests send themselves.
@MainActor
public final class FakeSystemSessionEvents: SystemSessionEventSource {
    private var handler: (@MainActor @Sendable (SystemSessionEvent) -> Void)?
    public var isStarted: Bool { handler != nil }

    public init() {}

    public func start(_ handler: @escaping @MainActor @Sendable (SystemSessionEvent) -> Void) {
        self.handler = handler
    }

    public func stop() {
        handler = nil
    }

    public func send(_ event: SystemSessionEvent) {
        handler?(event)
    }
}
