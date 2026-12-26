import Carbon
import Foundation
import Synchronization
import ZenithCore

/// In-memory simulated Carbon backend for headless unit tests and CI automation.
public final class SimulatedCarbonBackend: CarbonHotKeyBackendProtocol, Sendable {
    private struct State {
        var registeredCombinations: [UInt32: (keyCode: UInt32, modifiers: UInt32)] = [:]
        var registeredRefs: Set<UInt32> = []
        var handler: (@Sendable (UInt32) -> Void)?
        var shouldFailRegistration = false
        var failingKeyCodes: Set<UInt32> = []
        var simulatedErrorCode: OSStatus = -9878 // eventHotKeyExistsErr
    }

    private let state = Mutex(State())

    public var shouldFailRegistration: Bool {
        get { state.withLock { $0.shouldFailRegistration } }
        set { state.withLock { $0.shouldFailRegistration = newValue } }
    }

    public var failingKeyCodes: Set<UInt32> {
        get { state.withLock { $0.failingKeyCodes } }
        set { state.withLock { $0.failingKeyCodes = newValue } }
    }

    public var simulatedErrorCode: OSStatus {
        get { state.withLock { $0.simulatedErrorCode } }
        set { state.withLock { $0.simulatedErrorCode = newValue } }
    }

    public init() {}

    public var registeredRefsCount: Int { state.withLock { $0.registeredRefs.count } }

    public func register(keyCode: UInt32, modifiers: UInt32, signature: OSType, id: UInt32) -> (status: OSStatus, ref: EventHotKeyRef?) {
        let status: OSStatus = state.withLock { state in
            if state.shouldFailRegistration || state.failingKeyCodes.contains(keyCode) {
                return state.simulatedErrorCode
            }

            // Detect duplicate key combination
            for (_, existing) in state.registeredCombinations {
                if existing.keyCode == keyCode && existing.modifiers == modifiers {
                    return OSStatus(eventHotKeyExistsErr)
                }
            }

            state.registeredCombinations[id] = (keyCode, modifiers)
            state.registeredRefs.insert(id)
            return noErr
        }

        return (status, status == noErr ? EventHotKeyRef(bitPattern: UInt(id)) : nil)
    }

    public func unregister(ref: EventHotKeyRef) -> OSStatus {
        let id = UInt32(UInt(bitPattern: ref))
        state.withLock {
            $0.registeredCombinations.removeValue(forKey: id)
            $0.registeredRefs.remove(id)
        }
        return noErr
    }

    public func installHandler(_ handler: @escaping @Sendable (UInt32) -> Void) -> OSStatus {
        state.withLock { $0.handler = handler }
        return noErr
    }

    public func removeHandler() -> OSStatus {
        state.withLock { $0.handler = nil }
        return noErr
    }

    /// Simulates a global keypress event in headless testing.
    public func simulateKeyPress(hotKeyID: UInt32) {
        let callback = state.withLock { $0.handler }
        callback?(hotKeyID)
    }
}
