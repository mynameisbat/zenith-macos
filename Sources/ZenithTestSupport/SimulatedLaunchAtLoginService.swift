import Foundation
import Synchronization
import ZenithCore

/// Headless test mock for LaunchAtLoginServiceProtocol enabling deterministic unit testing.
public final class SimulatedLaunchAtLoginService: LaunchAtLoginServiceProtocol, Sendable {
    private struct State {
        var status: LaunchAtLoginStatus
        var shouldThrow = false
        var shouldThrowOnEnable: LaunchAtLoginError?
        var shouldThrowOnDisable: LaunchAtLoginError?
        var enableCallCount = 0
        var disableCallCount = 0
    }

    private let state: Mutex<State>

    public var shouldThrow: Bool {
        get { state.withLock { $0.shouldThrow } }
        set { state.withLock { $0.shouldThrow = newValue } }
    }

    public var shouldThrowOnEnable: LaunchAtLoginError? {
        get { state.withLock { $0.shouldThrowOnEnable } }
        set { state.withLock { $0.shouldThrowOnEnable = newValue } }
    }

    public var shouldThrowOnDisable: LaunchAtLoginError? {
        get { state.withLock { $0.shouldThrowOnDisable } }
        set { state.withLock { $0.shouldThrowOnDisable = newValue } }
    }

    public var enableCallCount: Int { state.withLock { $0.enableCallCount } }

    public var disableCallCount: Int { state.withLock { $0.disableCallCount } }

    public init(initialStatus: LaunchAtLoginStatus = .notRegistered) {
        self.state = Mutex(State(status: initialStatus))
    }

    public convenience init(initialState: Bool) {
        self.init(initialStatus: initialState ? .enabled : .notRegistered)
    }

    public var isEnabled: Bool { state.withLock { $0.status == .enabled } }

    public var status: LaunchAtLoginStatus { state.withLock { $0.status } }

    public func setStatus(_ newStatus: LaunchAtLoginStatus) {
        state.withLock { $0.status = newStatus }
    }

    public func enable() throws {
        try state.withLock { state throws(LaunchAtLoginError) in
            state.enableCallCount += 1
            if state.shouldThrow {
                throw LaunchAtLoginError.registrationFailed("Simulated registration failure")
            }
            if let error = state.shouldThrowOnEnable {
                throw error
            }
            state.status = .enabled
        }
    }

    public func disable() throws {
        try state.withLock { state throws(LaunchAtLoginError) in
            state.disableCallCount += 1
            if state.shouldThrow {
                throw LaunchAtLoginError.registrationFailed("Simulated unregistration failure")
            }
            if let error = state.shouldThrowOnDisable {
                throw error
            }
            state.status = .notRegistered
        }
    }

    public func resetCallCounts() {
        state.withLock {
            $0.enableCallCount = 0
            $0.disableCallCount = 0
        }
    }
}
