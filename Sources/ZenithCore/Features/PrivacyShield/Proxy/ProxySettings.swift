import Foundation
import Synchronization

/// What the user and the tests can change while connections are being served.
final class ProxySettings: Sendable {
    struct Values: Sendable {
        var provider: DoHProvider = .cloudflare
        var resolver: any DoHResolverProtocol = DoHResolver.shared
        var blocklist: TrackerBlocklist?
        /// Total open connections (each tunnel uses two: client side and upstream side).
        var maxConnections = 1024
        /// How long a client may take to send a complete request head before it is dropped.
        var requestHeaderTimeout: TimeInterval = 10
        /// How long an established connection may stay silent in both directions before it is closed.
        var idleTimeout: TimeInterval = 600

        var accessPolicy: ProxyAccessPolicy { ProxyAccessPolicy(provider: provider, blocklist: blocklist) }
    }

    private let values = Mutex(Values())

    var current: Values { values.withLock { $0 } }

    func set<Value: Sendable>(_ key: WritableKeyPath<Values, Value> & Sendable, to newValue: Value) {
        values.withLock { $0[keyPath: key] = newValue }
    }
}
