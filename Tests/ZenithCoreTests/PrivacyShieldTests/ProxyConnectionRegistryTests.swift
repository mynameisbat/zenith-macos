import Foundation
import Synchronization
import Testing

@testable import ZenithCore

private final class FakeConnection: ProxyConnection {
    private let state = Mutex((cancels: 0, registeredAtCancel: nil as Int?))
    private let registry: ProxyConnectionRegistry

    init(_ registry: ProxyConnectionRegistry) { self.registry = registry }

    var cancels: Int { state.withLock { $0.cancels } }
    var registeredAtCancel: Int? { state.withLock { $0.registeredAtCancel } }

    func cancel() {
        // Takes the registry's lock: deadlocks if a connection were cancelled while it is held.
        let count = registry.count
        state.withLock {
            $0.cancels += 1
            $0.registeredAtCancel = count
        }
    }
}

private final class FakeClock: Sendable {
    private let time = Mutex(Date(timeIntervalSince1970: 1_000))
    var now: Date { time.withLock { $0 } }
    func advance(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
}

@Suite("Proxy connection registry")
struct ProxyConnectionRegistryTests {
    private let clock = FakeClock()
    private let registry: ProxyConnectionRegistry

    init() {
        let clock = clock
        registry = ProxyConnectionRegistry(now: { clock.now })
    }

    private func connection(awaitingHead: Bool = false) -> FakeConnection {
        let connection = FakeConnection(registry)
        #expect(registry.register(connection, awaitingRequestHead: awaitingHead))
        return connection
    }

    @Test("PRG-01: Closing forgets the connections before cancelling them")
    func forgetThenCancel() {
        let client = connection(), upstream = connection()
        registry.close(client, upstream)
        #expect(registry.count == 0)
        #expect(client.cancels == 1 && upstream.cancels == 1)
        #expect(client.registeredAtCancel == 0 && upstream.registeredAtCancel == 0)
    }

    @Test("PRG-02: Only connections silent for longer than the timeout are swept")
    func idleSweep() {
        let quiet = connection(), busy = connection()
        clock.advance(400)
        registry.touch(busy)
        clock.advance(300)
        registry.closeIdle(after: 600)
        #expect(quiet.cancels == 1 && busy.cancels == 0)
        #expect(registry.count == 1)
        clock.advance(301)
        registry.closeIdle(after: 600)
        #expect(busy.cancels == 1 && registry.count == 0)
    }

    @Test("PRG-03: Touching a connection that was forgotten does not bring it back")
    func touchAfterClose() {
        let gone = connection()
        registry.close(gone)
        registry.touch(gone)
        registry.markTunnelStarted(gone)
        #expect(registry.count == 0 && !registry.isTunnelStarted(gone))
    }

    @Test("PRG-04: A request head is claimed once; expiry drops only a connection still waiting")
    func requestHead() {
        let answered = connection(awaitingHead: true), silent = connection(awaitingHead: true)
        #expect(registry.claimRequestHead(answered))
        #expect(!registry.claimRequestHead(answered))
        registry.expireRequestHead(answered)
        registry.expireRequestHead(silent)
        #expect(answered.cancels == 0 && silent.cancels == 1)
        #expect(!registry.claimRequestHead(silent))
    }

    @Test("PRG-05: A tunnel is started until its upstream is forgotten")
    func tunnelStarted() {
        let upstream = connection()
        #expect(!registry.isTunnelStarted(upstream))
        registry.markTunnelStarted(upstream)
        #expect(registry.isTunnelStarted(upstream))
        registry.close(upstream)
        #expect(!registry.isTunnelStarted(upstream))
    }

    @Test("PRG-06: closeAll cancels everything and takes nothing more until the sweep starts again")
    func closeAll() {
        let first = connection(), second = connection()
        registry.closeAll()
        #expect(first.cancels == 1 && second.cancels == 1 && registry.count == 0)
        #expect(!registry.register(FakeConnection(registry)))

        registry.startSweeping(on: DispatchQueue(label: "registry.test"), idleTimeout: { 600 })
        defer { registry.closeAll() }
        #expect(registry.register(FakeConnection(registry)))
    }

    @Test("PRG-07: Draining cuts what is still open of the snapshot and spares what came after")
    func draining() {
        let finished = connection(), open = connection()
        let snapshot = registry.beginDraining()
        registry.close(finished)
        let later = connection()
        registry.closeDrained(snapshot)
        #expect(finished.cancels == 1 && open.cancels == 1 && later.cancels == 0)
        #expect(registry.count == 1)
        // Something is still open, so upstreams are still taken in.
        #expect(registry.register(FakeConnection(registry)))
    }

    @Test("PRG-08: Once a drain has run out of connections, nothing more is taken in")
    func drainedEmpty() {
        let open = connection()
        registry.closeDrained(registry.beginDraining())
        #expect(open.cancels == 1)
        #expect(!registry.register(FakeConnection(registry)))
    }

    @Test("PRG-09: A restart during a drain keeps the registry open after the old connections are cut")
    func restartDuringDrain() {
        let old = connection()
        let snapshot = registry.beginDraining()
        registry.startSweeping(on: DispatchQueue(label: "registry.test"), idleTimeout: { 600 })
        defer { registry.closeAll() }
        registry.closeDrained(snapshot)
        #expect(old.cancels == 1)
        #expect(registry.register(FakeConnection(registry)))
    }
}
