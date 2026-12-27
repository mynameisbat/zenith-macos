import Foundation
import Network

/// Lightweight native local proxy server that intercepts client requests, resolves targets via DoH,
/// and fragments TLS ClientHello handshakes to circumvent ISP DPI firewalls.
///
/// This is the facade over the parts in `Proxy/`: the listener, the registry of open connections, and the handler that
/// takes each request to its destination.
public final class LocalProxyServer: Sendable {
    public static let shared = LocalProxyServer()

    private let queue: DispatchQueue
    private let settings = ProxySettings()
    private let registry = ProxyConnectionRegistry()
    private let listener: ProxyListener
    private let handler: ProxyRequestHandler

    public init(recorder: any ProxyTrafficRecorder = LiveProxyTrafficRecorder()) {
        let queue = DispatchQueue(label: "com.zenith.privacyshield.proxy", qos: .userInitiated)
        self.queue = queue
        listener = ProxyListener(queue: queue)
        handler = ProxyRequestHandler(queue: queue, registry: registry, settings: settings, listener: listener, recorder: recorder)
    }

    public var isRunning: Bool { listener.isRunning }

    public var port: UInt16 {
        get { listener.port }
        set { listener.port = newValue }
    }

    public var provider: DoHProvider {
        get { settings.current.provider }
        set { settings.set(\.provider, to: newValue) }
    }

    /// What turns names into addresses. Tests put a fake here; the app uses `DoHResolver.shared`.
    public var resolver: DoHResolverProtocol {
        get { settings.current.resolver }
        set { settings.set(\.resolver, to: newValue) }
    }

    /// Domains the proxy refuses to connect to. Nil, or a list with nothing in it, blocks nothing. A blocked
    /// connection is answered with `403 Forbidden` before any DoH lookup is made for it.
    public var blocklist: TrackerBlocklist? {
        get { settings.current.blocklist }
        set { settings.set(\.blocklist, to: newValue) }
    }

    /// Called when a listener that was already accepting connections fails on its own (not through `stop()`),
    /// so the owner can undo anything that depends on it, such as the system proxy.
    public var onUnexpectedStop: (@Sendable () -> Void)? {
        get { listener.onUnexpectedStop }
        set { listener.onUnexpectedStop = newValue }
    }

    // Limits are read from connection callbacks; tests lower them before calling `start`. See `ProxySettings.Values`.

    var maxConnections: Int {
        get { settings.current.maxConnections }
        set { settings.set(\.maxConnections, to: newValue) }
    }

    var requestHeaderTimeout: TimeInterval {
        get { settings.current.requestHeaderTimeout }
        set { settings.set(\.requestHeaderTimeout, to: newValue) }
    }

    var idleTimeout: TimeInterval {
        get { settings.current.idleTimeout }
        set { settings.set(\.idleTimeout, to: newValue) }
    }

    /// Starts listening on 127.0.0.1:<port>. Binding completes asynchronously; use `startAndAwaitReady`
    /// when something must only be wired up once the port is really accepting connections.
    public func start(port: UInt16 = 8080, provider: DoHProvider = .cloudflare) throws {
        try startListener(port: port, provider: provider, onTransition: nil)
    }

    /// Starts listening and returns only once the listener is bound and accepting connections.
    /// Throws (and leaves the server stopped) if the port is unavailable or binding takes longer than `timeout`.
    public func startAndAwaitReady(
        port: UInt16 = 8080,
        provider: DoHProvider = .cloudflare,
        timeout: TimeInterval = 3
    ) async throws {
        try await listener.awaitReady(
            port: port,
            timeout: timeout,
            start: { try startListener(port: port, provider: provider, onTransition: $0) },
            abort: { stop() }
        )
    }

    private func startListener(port: UInt16, provider: DoHProvider, onTransition: ProxyListener.Transition?) throws {
        try listener.start(
            port: port,
            prepare: {
                self.provider = provider
                // A tunnel holds two sockets; the 256 an app launched from Finder is given runs out with a few busy tabs.
                FileDescriptorLimit.raiseSoftLimit()
            },
            willAccept: {
                registry.startSweeping(on: queue) { [settings] in settings.current.idleTimeout }
            },
            onConnection: { [weak handler] connection in handler?.accept(connection) },
            onFailure: { [weak self] in self?.stop() },
            onTransition: onTransition
        )
    }

    /// Stops accepting new connections but lets the ones already open keep relaying until they end on their own, or
    /// until `gracePeriod` has passed, when whatever is left is closed. Cutting a live tunnel kills the stream another
    /// app holds through it (a download, a streaming response, a WebSocket); once the system proxy has been switched
    /// back, that app's new connections no longer come here, so there is no reason to cut the old ones at once.
    /// `stop()` still closes everything immediately, including connections left draining by this call.
    public func stop(gracePeriod: TimeInterval) {
        guard gracePeriod > 0 else {
            stop()
            return
        }
        let draining = registry.beginDraining()
        listener.cancel()
        queue.asyncAfter(deadline: .now() + gracePeriod) { [weak registry] in
            registry?.closeDrained(draining)
        }
    }

    /// Stops listening and terminates all active connections, including any left draining by `stop(gracePeriod:)`.
    public func stop() {
        listener.cancel()
        registry.closeAll()
    }
}
