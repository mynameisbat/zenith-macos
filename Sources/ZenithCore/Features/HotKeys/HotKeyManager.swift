import Foundation
import Carbon
import Synchronization

// MARK: - Carbon Backend Driver Protocol

/// Abstract driver protocol for Carbon HIToolbox HotKey C APIs.
/// Decouples HotKeyManager from direct OS C-functions to support deterministic headless testing.
public protocol CarbonHotKeyBackendProtocol: AnyObject, Sendable {
    /// Registers a shortcut combination with the OS WindowServer or simulation engine.
    func register(keyCode: UInt32, modifiers: UInt32, signature: OSType, id: UInt32) -> (status: OSStatus, ref: EventHotKeyRef?)

    /// Unregisters an existing hotkey reference.
    func unregister(ref: EventHotKeyRef) -> OSStatus

    /// Installs a dispatcher handler invoked whenever a registered hotkey is pressed.
    func installHandler(_ handler: @escaping @Sendable (UInt32) -> Void) -> OSStatus

    /// Removes the installed hotkey dispatcher handler.
    func removeHandler() -> OSStatus
}

// MARK: - Production System Carbon Backend

/// Real macOS Carbon HIToolbox implementation using RegisterEventHotKey and InstallEventHandler.
/// Requires ZERO Accessibility permissions (`AXIsProcessTrusted`).
public final class SystemCarbonBackend: CarbonHotKeyBackendProtocol, Sendable {
    public static let shared = SystemCarbonBackend()

    /// The process-wide dispatcher: Carbon takes a C function, so its handler cannot live in an instance.
    private struct Dispatcher {
        var handler: (@Sendable (UInt32) -> Void)?
        /// The `EventHandlerRef` as a number, which is Sendable.
        var eventHandlerRef: UInt?
    }

    private static let dispatcher = Mutex(Dispatcher())

    public init() {}

    public func register(keyCode: UInt32, modifiers: UInt32, signature: OSType, id: UInt32) -> (status: OSStatus, ref: EventHotKeyRef?) {
        let hotKeyID = EventHotKeyID(signature: signature, id: id)
        var outRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &outRef
        )
        return (status, outRef)
    }

    public func unregister(ref: EventHotKeyRef) -> OSStatus {
        UnregisterEventHotKey(ref)
    }

    public func installHandler(_ handler: @escaping @Sendable (UInt32) -> Void) -> OSStatus {
        // Held over InstallEventHandler, which calls nothing back, so two callers cannot install twice.
        Self.dispatcher.withLock { dispatcher in
            dispatcher.handler = handler
            guard dispatcher.eventHandlerRef == nil else { return noErr }

            var spec = EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            )

            var installed: EventHandlerRef?
            let status = InstallEventHandler(
                GetApplicationEventTarget(),
                { (callRef, event, userData) -> OSStatus in
                    guard let event = event else { return OSStatus(eventNotHandledErr) }

                    var hotKeyID = EventHotKeyID()
                    let status = GetEventParameter(
                        event,
                        EventParamName(kEventParamDirectObject),
                        EventParamType(typeEventHotKeyID),
                        nil,
                        MemoryLayout<EventHotKeyID>.size,
                        nil,
                        &hotKeyID
                    )

                    guard status == noErr, hotKeyID.signature == HotKeyManager.signature else {
                        return OSStatus(eventNotHandledErr)
                    }

                    let handler = SystemCarbonBackend.dispatcher.withLock { $0.handler }

                    if let handler = handler {
                        if Thread.isMainThread {
                            handler(hotKeyID.id)
                        } else {
                            DispatchQueue.main.async {
                                handler(hotKeyID.id)
                            }
                        }
                        return noErr
                    }

                    return OSStatus(eventNotHandledErr)
                },
                1,
                &spec,
                nil,
                &installed
            )

            dispatcher.eventHandlerRef = installed.map { UInt(bitPattern: $0) }
            return status
        }
    }

    public func removeHandler() -> OSStatus {
        Self.dispatcher.withLock { dispatcher in
            dispatcher.handler = nil
            if let ref = dispatcher.eventHandlerRef.flatMap({ EventHandlerRef(bitPattern: $0) }) {
                let status = RemoveEventHandler(ref)
                dispatcher.eventHandlerRef = nil
                return status
            }
            return noErr
        }
    }
}

// MARK: - HotKey Manager Implementation

/// Production zero-permission Carbon Global HotKey Manager.
/// Uses Carbon Event Manager (RegisterEventHotKey / InstallEventHandler)
/// to listen for system-wide shortcuts with zero Accessibility permissions required.
public final class HotKeyManager: HotKeyServiceProtocol, Sendable {
    public static let shared = HotKeyManager()

    /// OSType signature for Zenith: 'GGHK' = 0x4747484B
    public static let signature: OSType = 0x4747484B

    private struct State {
        var registeredHotKeys: [String: HotKeyDefinition] = [:]
        /// `EventHotKeyRef`s as numbers, which are Sendable.
        var hotKeyRefs: [String: UInt] = [:]
        var numericIds: [String: UInt32] = [:]
        var numericToId: [UInt32: String] = [:]
        var actionHandlers: [String: @Sendable () -> Void] = [:]
        var nextNumericId: UInt32 = 1
    }

    /// Held over the backend's register and unregister calls, which call nothing back: a rebinding with its rollback
    /// is one step. Handlers are always run outside it.
    private let state = Mutex(State())
    private let backend: CarbonHotKeyBackendProtocol

    public init(backend: CarbonHotKeyBackendProtocol = SystemCarbonBackend.shared) {
        self.backend = backend
        _ = backend.installHandler { [weak self] numericId in
            self?.handleTrigger(numericId: numericId)
        }
    }

    deinit {
        unregisterAll()
    }

    // MARK: - HotKeyServiceProtocol Implementation

    @discardableResult
    public func registerHotKey(_ definition: HotKeyDefinition, handler: @escaping @Sendable () -> Void) -> Bool {
        state.withLock { register(definition, handler: handler, in: &$0) }
    }

    private func register(
        _ definition: HotKeyDefinition, handler: @escaping @Sendable () -> Void, in state: inout State
    ) -> Bool {
        // 1. Conflict detection: reject if another action already registered this key combination
        for (existingId, existing) in state.registeredHotKeys {
            if existingId != definition.id,
               existing.keyCode == definition.keyCode,
               existing.carbonModifiers == definition.carbonModifiers {
                return false
            }
        }

        // 2. Rebinding: if same action ID already registered
        if let existing = state.registeredHotKeys[definition.id] {
            // Case 2a: If key combination is identical, update action handler and definition in-place
            // without calling Carbon's RegisterEventHotKey (avoiding -9878: eventHotKeyExistsErr)
            if existing.keyCode == definition.keyCode && existing.carbonModifiers == definition.carbonModifiers {
                state.registeredHotKeys[definition.id] = definition
                state.actionHandlers[definition.id] = handler
                return true
            }

            // Case 2b: If changing key combination, take backup snapshot for rollback
            let backupDefinition = existing
            let backupNumId = state.numericIds[definition.id]
            let backupHandler = state.actionHandlers[definition.id]

            internalUnregister(id: definition.id, in: &state)

            let numId = state.nextNumericId
            state.nextNumericId += 1

            if let ref = registerWithBackend(definition, numericId: numId) {
                record(definition, ref: ref, numericId: numId, handler: handler, in: &state)
                return true
            } else {
                // Rollback and restore previous shortcut
                let restoreNumId = backupNumId ?? {
                    let n = state.nextNumericId
                    state.nextNumericId += 1
                    return n
                }()
                if let restoredRef = registerWithBackend(backupDefinition, numericId: restoreNumId) {
                    state.registeredHotKeys[definition.id] = backupDefinition
                    state.hotKeyRefs[definition.id] = restoredRef
                    state.numericIds[definition.id] = restoreNumId
                    state.numericToId[restoreNumId] = definition.id
                    if let bh = backupHandler {
                        state.actionHandlers[definition.id] = bh
                    }
                }
                return false
            }
        }

        // 3. New action ID registration
        let numId = state.nextNumericId
        state.nextNumericId += 1

        guard let ref = registerWithBackend(definition, numericId: numId) else {
            return false
        }

        record(definition, ref: ref, numericId: numId, handler: handler, in: &state)

        return true
    }

    /// The new reference as a number, nil when the system refused the combination.
    private func registerWithBackend(_ definition: HotKeyDefinition, numericId: UInt32) -> UInt? {
        let result = backend.register(
            keyCode: definition.keyCode,
            modifiers: definition.carbonModifiers,
            signature: Self.signature,
            id: numericId
        )
        guard result.status == noErr, let ref = result.ref else { return nil }
        return UInt(bitPattern: ref)
    }

    private func record(
        _ definition: HotKeyDefinition, ref: UInt, numericId: UInt32,
        handler: @escaping @Sendable () -> Void, in state: inout State
    ) {
        state.registeredHotKeys[definition.id] = definition
        state.hotKeyRefs[definition.id] = ref
        state.numericIds[definition.id] = numericId
        state.numericToId[numericId] = definition.id
        state.actionHandlers[definition.id] = handler
    }

    public func unregisterHotKey(_ definition: HotKeyDefinition) {
        unregisterHotKey(id: definition.id)
    }

    public func unregisterHotKey(id: String) {
        state.withLock { internalUnregister(id: id, in: &$0) }
    }

    public func unregisterAll() {
        state.withLock { state in
            let ids = Array(state.registeredHotKeys.keys)
            for id in ids {
                internalUnregister(id: id, in: &state)
            }
        }
    }

    private func internalUnregister(id: String, in state: inout State) {
        if let ref = state.hotKeyRefs.removeValue(forKey: id).flatMap({ EventHotKeyRef(bitPattern: $0) }) {
            _ = backend.unregister(ref: ref)
        }
        if let numId = state.numericIds.removeValue(forKey: id) {
            state.numericToId.removeValue(forKey: numId)
        }
        state.registeredHotKeys.removeValue(forKey: id)
        state.actionHandlers.removeValue(forKey: id)
    }

    // MARK: - Trigger Handling

    private func handleTrigger(numericId: UInt32) {
        let handler: (@Sendable () -> Void)? = state.withLock {
            guard let actionId = $0.numericToId[numericId] else { return nil }
            return $0.actionHandlers[actionId]
        }

        // Dispatched OUTSIDE lock to prevent re-entrant deadlocks
        handler?()
    }

    // MARK: - Inspection & Diagnostics

    public var registeredCount: Int {
        state.withLock { $0.registeredHotKeys.count }
    }

    public var registeredHotKeys: [String: HotKeyDefinition] {
        state.withLock { $0.registeredHotKeys }
    }

    public func isRegistered(id: String) -> Bool {
        state.withLock { $0.registeredHotKeys[id] != nil }
    }

    public func carbonId(for id: String) -> UInt32? {
        state.withLock { $0.numericIds[id] }
    }

    /// Finds any registered hotkey conflicting with the target definition.
    public func findConflict(for definition: HotKeyDefinition) -> HotKeyDefinition? {
        state.withLock { state in
            for (id, existing) in state.registeredHotKeys {
                if id != definition.id,
                   existing.keyCode == definition.keyCode,
                   existing.carbonModifiers == definition.carbonModifiers {
                    return existing
                }
            }
            return nil
        }
    }

    /// Dynamically re-registers a hotkey when changed in settings, preserving its existing handler closure.
    @discardableResult
    public func reRegister(definition: HotKeyDefinition) -> Bool {
        guard let existingHandler = state.withLock({ $0.actionHandlers[definition.id] }) else {
            return false
        }
        return registerHotKey(definition, handler: existingHandler)
    }

    // MARK: - Simulation Helpers

    @discardableResult
    public func simulateHotKeyTrigger(id: String) -> Bool {
        let handler = state.withLock { $0.actionHandlers[id] }

        guard let handler = handler else { return false }
        handler()
        return true
    }

    @discardableResult
    public func simulateTrigger(hotKeyId: String) -> Bool {
        simulateHotKeyTrigger(id: hotKeyId)
    }
}

/// Convenience alias matching architecture documentation.
public typealias CarbonHotKeyManager = HotKeyManager
