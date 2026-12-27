import Foundation
import Synchronization
import ZenithCore

/// Mock hotkey service tracking registrations and simulating keystroke triggers.
public final class MockHotKeyService: HotKeyServiceProtocol, Sendable {
    private struct State {
        var registeredHotKeys: [String: HotKeyDefinition] = [:]
        var handlers: [String: @Sendable () -> Void] = [:]
        var invokedHotKeys: [String: Int] = [:]
        var shouldRegistrationSucceed = true
        var unregisterCallCount = 0
    }

    private let state = Mutex(State())

    public init() {}

    // MARK: - Synchronized Public State Accessors

    /// Snapshot of currently registered hotkey definitions indexed by ID.
    public var registeredHotKeys: [String: HotKeyDefinition] { state.withLock { $0.registeredHotKeys } }

    /// Dictionary mapping hotkey ID to number of times it has been simulated/invoked.
    public var invokedHotKeys: [String: Int] { state.withLock { $0.invokedHotKeys } }

    /// Controls whether subsequent registerHotKey calls succeed or fail.
    public var shouldRegistrationSucceed: Bool {
        get { state.withLock { $0.shouldRegistrationSucceed } }
        set { state.withLock { $0.shouldRegistrationSucceed = newValue } }
    }

    /// Number of unregister operations performed.
    public var unregisterCallCount: Int { state.withLock { $0.unregisterCallCount } }

    // MARK: - HotKeyServiceProtocol Implementation

    public func registerHotKey(_ definition: HotKeyDefinition, handler: @escaping @Sendable () -> Void) -> Bool {
        state.withLock {
            guard $0.shouldRegistrationSucceed else { return false }
            $0.registeredHotKeys[definition.id] = definition
            $0.handlers[definition.id] = handler
            return true
        }
    }

    public func unregisterHotKey(_ definition: HotKeyDefinition) {
        unregisterHotKey(id: definition.id)
    }

    public func unregisterHotKey(id: String) {
        state.withLock {
            $0.registeredHotKeys.removeValue(forKey: id)
            $0.handlers.removeValue(forKey: id)
            $0.unregisterCallCount += 1
        }
    }

    public func unregisterAll() {
        state.withLock {
            $0.registeredHotKeys.removeAll()
            $0.handlers.removeAll()
            $0.unregisterCallCount += 1
        }
    }

    // MARK: - Simulation & Testing Helpers

    /// Simulates pressing the global keyboard shortcut associated with the provided ID.
    /// Handlers are dispatched OUTSIDE the lock to prevent reentrant deadlocks.
    @discardableResult
    public func simulateHotKeyTrigger(id: String) -> Bool {
        let handler: (@Sendable () -> Void)? = state.withLock {
            guard let handler = $0.handlers[id] else { return nil }
            $0.invokedHotKeys[id, default: 0] += 1
            return handler
        }
        guard let handler else { return false }

        handler()
        return true
    }

    /// Convenience alias matching simulateTrigger(hotKeyId:) in test suites.
    @discardableResult
    public func simulateTrigger(hotKeyId: String) -> Bool {
        simulateHotKeyTrigger(id: hotKeyId)
    }

    /// Returns whether a hotkey with the given ID is currently registered.
    public func isRegistered(id: String) -> Bool {
        state.withLock { $0.registeredHotKeys[id] != nil }
    }

    /// Returns the number of times a specific hotkey was simulated/invoked.
    public func invocationCount(for id: String) -> Int {
        state.withLock { $0.invokedHotKeys[id, default: 0] }
    }

    /// Resets all mock registration and invocation state.
    public func reset() {
        state.withLock { $0 = State() }
    }
}
