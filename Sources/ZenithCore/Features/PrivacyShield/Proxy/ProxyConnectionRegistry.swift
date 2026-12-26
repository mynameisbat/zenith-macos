import Foundation
import Synchronization

/// What the registry needs of a connection (an `NWConnection`; a fake in tests).
protocol ProxyConnection: AnyObject, Sendable {
    func cancel()
}

/// The connections the proxy holds open, on both sides of the relay, and what it knows about each: when it was last
/// heard from, whether its request head is still awaited, whether its tunnel is piping.
///
/// A connection is always forgotten before it is cancelled, and never cancelled while the lock is held.
final class ProxyConnectionRegistry: Sendable {
    private struct Entry {
        let connection: any ProxyConnection
        var lastActivity: Date
        var awaitingRequestHead: Bool
        var tunnelStarted = false
    }

    private struct State {
        var entries: [ObjectIdentifier: Entry] = [:]
        var sweepTimer: (any DispatchSourceTimer)?
        /// Everything was closed (`closeAll`, or a drain that ran out of connections): nothing new is taken in.
        var isClosed = false
        var isDraining = false
    }

    private let state = Mutex(State())
    private let now: @Sendable () -> Date

    init(now: @escaping @Sendable () -> Date = { Date() }) {
        self.now = now
    }

    var count: Int { state.withLock { $0.entries.count } }

    /// Takes a connection in. Refuses (and leaves it to the caller) once everything has been closed, because nothing
    /// would ever sweep it.
    func register(_ connection: any ProxyConnection, awaitingRequestHead: Bool = false) -> Bool {
        let time = now()
        return state.withLock { state in
            guard !state.isClosed else { return false }
            state.entries[ObjectIdentifier(connection)] = Entry(
                connection: connection,
                lastActivity: time,
                awaitingRequestHead: awaitingRequestHead
            )
            return true
        }
    }

    /// Forgets the connections, then cancels them.
    func close(_ connections: any ProxyConnection...) {
        state.withLock { state in
            for connection in connections {
                state.entries[ObjectIdentifier(connection)] = nil
            }
        }
        for connection in connections {
            connection.cancel()
        }
    }

    func touch(_ connection: any ProxyConnection) {
        let time = now()
        state.withLock { $0.entries[ObjectIdentifier(connection)]?.lastActivity = time }
    }

    /// The request head is complete. False when the connection was already dropped (header timeout, sweep, stop).
    func claimRequestHead(_ connection: any ProxyConnection) -> Bool {
        state.withLock { state in
            let id = ObjectIdentifier(connection)
            guard state.entries[id]?.awaitingRequestHead == true else { return false }
            state.entries[id]?.awaitingRequestHead = false
            return true
        }
    }

    /// The time for the request head is up: drops the connection if the head still has not arrived.
    func expireRequestHead(_ connection: any ProxyConnection) {
        if claimRequestHead(connection) {
            close(connection)
        }
    }

    func markTunnelStarted(_ upstream: any ProxyConnection) {
        state.withLock { $0.entries[ObjectIdentifier(upstream)]?.tunnelStarted = true }
    }

    func isTunnelStarted(_ upstream: any ProxyConnection) -> Bool {
        state.withLock { $0.entries[ObjectIdentifier(upstream)]?.tunnelStarted == true }
    }

    // MARK: - Idle sweep

    /// Opens the registry and periodically closes connections that have been silent for longer than `idleTimeout`.
    func startSweeping(on queue: DispatchQueue, idleTimeout: @escaping @Sendable () -> TimeInterval) {
        let interval = min(30, max(0.05, idleTimeout() / 4))
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            self?.closeIdle(after: idleTimeout())
        }
        timer.resume()
        let previous = state.withLock { state in
            let previous = state.sweepTimer
            state.sweepTimer = timer
            state.isClosed = false
            state.isDraining = false
            return previous
        }
        previous?.cancel()
    }

    func closeIdle(after timeout: TimeInterval) {
        let cutoff = now().addingTimeInterval(-timeout)
        let stale = state.withLock { state in
            let stale = state.entries.filter { $0.value.lastActivity < cutoff }
            for id in stale.keys {
                state.entries[id] = nil
            }
            return stale.values.map(\.connection)
        }
        for connection in stale {
            connection.cancel()
        }
    }

    // MARK: - Stopping

    /// No new clients are coming: returns the connections open now, for `closeDrained` to cut later. Strong
    /// references, so an identifier cannot be reused by a connection accepted after a restart.
    func beginDraining() -> [any ProxyConnection] {
        state.withLock { state in
            state.isDraining = true
            return state.entries.values.map(\.connection)
        }
    }

    /// Closes what is still open of `draining`.
    func closeDrained(_ draining: [any ProxyConnection]) {
        let (stillOpen, idleTimer) = state.withLock { state in
            let stillOpen = draining.filter { state.entries[ObjectIdentifier($0)]?.connection === $0 }
            for connection in stillOpen {
                state.entries[ObjectIdentifier(connection)] = nil
            }
            // Not restarted in the meantime and nothing left to sweep: the idle timer has no more work.
            var idleTimer: (any DispatchSourceTimer)?
            if state.isDraining, state.entries.isEmpty {
                idleTimer = state.sweepTimer
                state.sweepTimer = nil
                state.isClosed = true
            }
            return (stillOpen, idleTimer)
        }
        idleTimer?.cancel()
        for connection in stillOpen {
            connection.cancel()
        }
    }

    /// Closes every connection, including any left draining, and stops the sweep.
    func closeAll() {
        let (connections, timer) = state.withLock { state in
            let connections = state.entries.values.map(\.connection)
            let timer = state.sweepTimer
            state.entries.removeAll()
            state.sweepTimer = nil
            state.isClosed = true
            return (connections, timer)
        }
        timer?.cancel()
        for connection in connections {
            connection.cancel()
        }
    }
}
