import Foundation
import Network

/// Lightweight native local proxy server that intercepts client requests, resolves targets via DoH,
/// and fragments TLS ClientHello handshakes to circumvent ISP DPI firewalls.
public final class LocalProxyServer: @unchecked Sendable {
    public static let shared = LocalProxyServer()

    private let lock = NSLock()
    private var _listener: NWListener?
    private var _isRunning: Bool = false
    /// When a listener was last cancelled (stop or replace), for `startAndAwaitReady`'s rebind retry.
    private var lastListenerCancel: Date?
    private let queue = DispatchQueue(label: "com.zenith.privacyshield.proxy", qos: .userInitiated)
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var lastActivity: [ObjectIdentifier: Date] = [:]
    private var awaitingRequestHead: Set<ObjectIdentifier> = []
    private var startedTunnels: Set<ObjectIdentifier> = []
    private var sweepTimer: DispatchSourceTimer?

    /// Limits below are read from connection callbacks; tests lower them before calling `start`.
    /// Total open connections (each tunnel uses two: client side and upstream side).
    var maxConnections = 1024
    /// How long a client may take to send a complete request head before it is dropped.
    var requestHeaderTimeout: TimeInterval = 10
    /// How long an established connection may stay silent in both directions before it is closed.
    var idleTimeout: TimeInterval = 600

    private static let maxRequestHeadBytes = 16 * 1024
    private static let headTerminator = Data("\r\n\r\n".utf8)

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isRunning
    }
    private var _provider: DoHProvider = .cloudflare
    private var _port: UInt16 = 8080

    private var _resolver: DoHResolverProtocol = DoHResolver.shared

    /// What turns names into addresses. Tests put a fake here; the app uses `DoHResolver.shared`.
    public var resolver: DoHResolverProtocol {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _resolver
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _resolver = newValue
        }
    }

    /// A filtering resolver (AdGuard DNS, NextDNS) answers an ad or tracker name with 0.0.0.0 / ::. That is a block,
    /// answered and counted like one of the list's; connecting there would reach this Mac itself.
    /// - Returns: Whether the connection was refused.
    private func refuseIfResolverBlocked(_ resolvedIP: String, host: String, port: UInt16, protocolType: String, clientConn: NWConnection) -> Bool {
        guard DoHResolver.isBlockingAnswer(resolvedIP) else { return false }
        Task { @MainActor in
            PrivacyShieldStatistics.shared.recordBlockedRequest(domain: host, port: port, protocolType: protocolType)
        }
        respondAndClose(clientConn, status: "403 Forbidden")
        return true
    }

    /// A filtering resolver in NXDOMAIN mode answers a blocked name with no address. From a resolver that filters, that
    /// is taken as a block (403, counted as blocked); from any other resolver it stays a failed lookup (502). A name
    /// that really does not exist is then also counted as blocked: the resolver's answer cannot tell the two apart.
    /// - Returns: Whether the connection was refused.
    private func refuseIfResolverBlocked(_ error: Error, host: String, port: UInt16, protocolType: String, clientConn: NWConnection) -> Bool {
        guard DoHResolver.isNoAddressError(error), provider(for: host).blocksAdsItself else { return false }
        Task { @MainActor in
            PrivacyShieldStatistics.shared.recordBlockedRequest(domain: host, port: port, protocolType: protocolType)
        }
        respondAndClose(clientConn, status: "403 Forbidden")
        return true
    }

    /// The resolver to ask for `host`: a name on the never-block list skips a resolver that filters ads itself.
    func provider(for host: String) -> DoHProvider {
        let current = provider
        if blocklist?.isNeverBlocked(host: host) == true {
            return current.neverBlockResolver
        }
        return current
    }

    /// TCP for both sides of the relay, with Nagle's algorithm off. The proxy forwards small writes as they come (the
    /// CONNECT reply, the ClientHello in two pieces for the anti-DPI split); with Nagle on, the second piece waited
    /// for the server's delayed ACK, which added 80–200 ms to every new HTTPS connection through the shield.
    /// The only address the proxy listens on.
    static let loopbackHost: NWEndpoint.Host = "127.0.0.1"

    static func relayTCPParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        return NWParameters(tls: nil, tcp: tcp)
    }

    /// Seconds an upstream connection may take to be established before the client is told 502.
    static let upstreamConnectTimeout = 20

    /// Parameters for a connection to the destination: no system proxy (that would be this proxy again), and a
    /// connect timeout, so a host that never answers fails instead of keeping the client waiting.
    static func upstreamTCPParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = upstreamConnectTimeout
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.preferNoProxies = true
        return parameters
    }

    public var provider: DoHProvider {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _provider
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _provider = newValue
        }
    }

    public var port: UInt16 {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _port
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _port = newValue
        }
    }

    private var _hasBeenReady = false
    private var _onUnexpectedStop: (@Sendable () -> Void)?

    /// Called when a listener that was already accepting connections fails on its own (not through `stop()`),
    /// so the owner can undo anything that depends on it, such as the system proxy.
    public var onUnexpectedStop: (@Sendable () -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onUnexpectedStop
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _onUnexpectedStop = newValue
        }
    }

    private var _blocklist: TrackerBlocklist?

    /// Domains the proxy refuses to connect to. Nil, or a list with nothing in it, blocks nothing. A blocked
    /// connection is answered with `403 Forbidden` before any DoH lookup is made for it.
    public var blocklist: TrackerBlocklist? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _blocklist
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _blocklist = newValue
        }
    }

    public init() {}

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
        // A listener cancelled a moment ago (off, then on again at once) still holds the port until Network.framework
        // has closed its socket, and binding then fails with "address in use". Only in that case, try again briefly;
        // a port another process holds still fails at once.
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            do {
                try await startOnce(port: port, provider: provider, timeout: max(deadline.timeIntervalSinceNow, 0.1))
                return
            } catch where Self.isAddressInUse(error) && recentlyCancelledListener && Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Seconds after cancelling a listener during which "address in use" is taken to be that listener's socket.
    static let rebindGracePeriod: TimeInterval = 1.5

    private var recentlyCancelledListener: Bool {
        lock.lock()
        defer { lock.unlock() }
        return lastListenerCancel.map { Date().timeIntervalSince($0) < Self.rebindGracePeriod } ?? false
    }

    static func isAddressInUse(_ error: Error) -> Bool {
        if case .posix(let code) = error as? NWError { return code == .EADDRINUSE }
        return (error as NSError).domain == NSPOSIXErrorDomain && (error as NSError).code == Int(EADDRINUSE)
    }

    private func startOnce(port: UInt16, provider: DoHProvider, timeout: TimeInterval) async throws {
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let gate = ReadinessGate(continuation)
                do {
                    try startListener(port: port, provider: provider) { gate.resolve($0) }
                } catch {
                    gate.resolve(.failure(error))
                    return
                }
                queue.asyncAfter(deadline: .now() + timeout) {
                    gate.resolve(.failure(NSError(
                        domain: "LocalProxyServer",
                        code: -2,
                        userInfo: [NSLocalizedDescriptionKey: "Proxy listener did not become ready on port \(port)"]
                    )))
                }
            }
        } catch {
            stop()
            throw error
        }
    }

    /// Resumes its continuation exactly once, whichever of ready / failed / timeout arrives first.
    private final class ReadinessGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?

        init(_ continuation: CheckedContinuation<Void, Error>) {
            self.continuation = continuation
        }

        func resolve(_ result: Result<Void, Error>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(with: result)
        }
    }

    private func startListener(
        port: UInt16,
        provider: DoHProvider,
        onTransition: (@Sendable (Result<Void, Error>) -> Void)?
    ) throws {
        lock.lock()
        if _isRunning {
            lock.unlock()
            onTransition?(.success(()))
            return
        }
        self._port = port
        self._provider = provider
        self._hasBeenReady = false
        lock.unlock()

        // A tunnel holds two sockets; the 256 an app launched from Finder is given runs out with a few busy tabs.
        FileDescriptorLimit.raiseSoftLimit()

        let parameters = Self.relayTCPParameters()
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw NSError(domain: "LocalProxyServer", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid port \(port)"])
        }
        // Bound to the loopback address itself: an interface type alone left the socket on `*:port` (lsof showed it),
        // reachable on the LAN address and refused only afterwards by the check below.
        parameters.requiredLocalEndpoint = .hostPort(host: Self.loopbackHost, port: nwPort)

        let newListener = try NWListener(using: parameters)
        newListener.newConnectionHandler = { [weak self] connection in
            guard let self = self else { return }
            if case let .hostPort(remoteHost, _) = connection.endpoint {
                let hostStr = "\(remoteHost)".components(separatedBy: "%")[0].lowercased()
                let isLoopback = hostStr == "127.0.0.1" ||
                                 hostStr == "::1" ||
                                 hostStr == "localhost" ||
                                 hostStr == "::ffff:127.0.0.1" ||
                                 hostStr.hasPrefix("127.") ||
                                 hostStr.hasPrefix("::ffff:127.")
                guard isLoopback else {
                    NSLog("[PrivacyShield] Rejecting unauthorized non-loopback connection from %@", hostStr)
                    connection.cancel()
                    return
                }
            } else {
                connection.cancel()
                return
            }

            self.lock.lock()
            let isFull = self.activeConnections.count >= self.maxConnections
            self.lock.unlock()
            guard !isFull else {
                NSLog("[PrivacyShield] Rejecting connection: %d open connections", self.maxConnections)
                connection.cancel()
                return
            }
            self.handleInboundConnection(connection)
        }

        newListener.stateUpdateHandler = { [weak self, weak newListener] state in
            guard let self = self else { return }
            self.lock.lock()
            // A listener that has been replaced (stopped, then started again quickly) reports `.cancelled` late; it must
            // not mark the new one as stopped, or the next start would create a second listener and lose this one.
            guard let newListener, self._listener === newListener else {
                self.lock.unlock()
                switch state {
                case .ready:
                    newListener?.cancel()
                case .failed(let error):
                    onTransition?(.failure(error))   // a start still waiting for this listener hears that it ended
                case .cancelled:
                    onTransition?(.failure(CancellationError()))
                default:
                    break
                }
                return
            }
            switch state {
            case .ready:
                // Port zero requests an ephemeral loopback endpoint. Publish its
                // actual port under the same lock before resuming the starter.
                if port == 0, let assigned = newListener.port {
                    self._port = assigned.rawValue
                }
                self._isRunning = true
                self._hasBeenReady = true
                self.lock.unlock()
                onTransition?(.success(()))
            case .failed(let error):
                let wasAccepting = self._hasBeenReady
                let onUnexpectedStop = self._onUnexpectedStop
                self.lock.unlock()
                NSLog("[PrivacyShield] Listener failed with error: \(error)")
                self.stop()
                onTransition?(.failure(error))
                if wasAccepting {
                    onUnexpectedStop?()
                }
            case .cancelled:
                self._isRunning = false
                self.lock.unlock()
                onTransition?(.failure(CancellationError()))
            default:
                self.lock.unlock()
            }
        }

        // Record the listener before starting it, so a bind failure reported on `queue` can always find and stop it.
        lock.lock()
        let replaced = self._listener
        self._listener = newListener
        self._isRunning = true
        lock.unlock()
        // Only one listener at a time: one left behind would keep accepting on the port after "off".
        if let replaced { noteListenerCancelled(); replaced.cancel() }
        newListener.start(queue: queue)
        startIdleSweep()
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
        lock.lock()
        let currentListener = _listener
        _listener = nil
        _isRunning = false
        // Strong references, so an identifier cannot be reused by a connection accepted after a restart.
        let draining = Array(activeConnections.values)
        lock.unlock()

        if let currentListener { noteListenerCancelled(); currentListener.cancel() }
        queue.asyncAfter(deadline: .now() + gracePeriod) { [weak self] in
            self?.closeDrained(draining)
        }
    }

    private func closeDrained(_ draining: [NWConnection]) {
        lock.lock()
        let stillOpen = draining.filter { activeConnections[ObjectIdentifier($0)] === $0 }
        for conn in stillOpen {
            let id = ObjectIdentifier(conn)
            activeConnections.removeValue(forKey: id)
            lastActivity.removeValue(forKey: id)
            awaitingRequestHead.remove(id)
            startedTunnels.remove(id)
        }
        // Not restarted in the meantime and nothing left to sweep: the idle timer has no more work.
        var idleTimer: DispatchSourceTimer?
        if _listener == nil, activeConnections.isEmpty {
            idleTimer = sweepTimer
            sweepTimer = nil
        }
        lock.unlock()
        idleTimer?.cancel()
        for conn in stillOpen {
            conn.cancel()
        }
    }

    /// Stops listening and terminates all active connections, including any left draining by `stop(gracePeriod:)`.
    public func stop() {
        lock.lock()
        let currentListener = _listener
        _listener = nil
        _isRunning = false

        let conns = Array(activeConnections.values)
        activeConnections.removeAll()
        lastActivity.removeAll()
        awaitingRequestHead.removeAll()
        startedTunnels.removeAll()
        let timer = sweepTimer
        sweepTimer = nil
        lock.unlock()

        timer?.cancel()
        if let currentListener { noteListenerCancelled(); currentListener.cancel() }
        for conn in conns {
            conn.cancel()
        }
    }

    private func noteListenerCancelled() {
        lock.lock()
        lastListenerCancel = Date()
        lock.unlock()
    }

    // MARK: - Connection Lifetime Management

    private func registerConnection(_ conn: NWConnection) {
        lock.lock()
        let id = ObjectIdentifier(conn)
        activeConnections[id] = conn
        lastActivity[id] = Date()
        lock.unlock()
    }

    private func unregisterConnection(_ conn: NWConnection) {
        lock.lock()
        let id = ObjectIdentifier(conn)
        activeConnections.removeValue(forKey: id)
        lastActivity.removeValue(forKey: id)
        awaitingRequestHead.remove(id)
        startedTunnels.remove(id)
        lock.unlock()
    }

    private func isTunnelStarted(_ remoteConn: NWConnection) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return startedTunnels.contains(ObjectIdentifier(remoteConn))
    }

    /// Registers an upstream connection, unless the server has been stopped (no listener and no idle sweep left).
    private func registerUpstream(_ conn: NWConnection) -> Bool {
        lock.lock()
        let stopped = _listener == nil && sweepTimer == nil
        lock.unlock()
        guard !stopped else {
            conn.cancel()
            return false
        }
        registerConnection(conn)
        return true
    }

    /// The destination could not be reached: drop the upstream and tell the client 502 instead of leaving it waiting.
    private func failUpstream(_ remoteConn: NWConnection, client clientConn: NWConnection) {
        unregisterConnection(remoteConn)
        remoteConn.stateUpdateHandler = nil
        remoteConn.cancel()
        respondAndClose(clientConn, status: "502 Bad Gateway")
    }

    private func closePair(_ conn1: NWConnection, _ conn2: NWConnection) {
        unregisterConnection(conn1)
        unregisterConnection(conn2)
        conn1.cancel()
        conn2.cancel()
    }

    private func touch(_ conn: NWConnection) {
        lock.lock()
        let id = ObjectIdentifier(conn)
        if lastActivity[id] != nil {
            lastActivity[id] = Date()
        }
        lock.unlock()
    }

    /// Periodically closes connections that have been silent for longer than `idleTimeout`.
    private func startIdleSweep() {
        let interval = min(30, max(0.05, idleTimeout / 4))
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            self?.closeIdleConnections()
        }
        lock.lock()
        let previous = sweepTimer
        sweepTimer = timer
        lock.unlock()
        previous?.cancel()
        timer.resume()
    }

    private func closeIdleConnections() {
        let cutoff = Date().addingTimeInterval(-idleTimeout)
        lock.lock()
        let staleIDs = activeConnections.keys.filter { (lastActivity[$0] ?? .distantPast) < cutoff }
        let stale = staleIDs.compactMap { activeConnections[$0] }
        for id in staleIDs {
            activeConnections.removeValue(forKey: id)
            lastActivity.removeValue(forKey: id)
        }
        lock.unlock()
        for conn in stale {
            conn.cancel()
        }
    }

    private func respondAndClose(_ clientConn: NWConnection, status: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        clientConn.send(
            content: Data(response.utf8),
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] _ in
                self?.unregisterConnection(clientConn)
                clientConn.cancel()
            }
        )
    }

    // MARK: - Inbound Connection Routing

    private func handleInboundConnection(_ clientConn: NWConnection) {
        registerConnection(clientConn)
        clientConn.start(queue: queue)

        // A client that never finishes its request must not hold a connection slot forever.
        let id = ObjectIdentifier(clientConn)
        lock.lock()
        awaitingRequestHead.insert(id)
        lock.unlock()
        queue.asyncAfter(deadline: .now() + requestHeaderTimeout) { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let stillWaiting = self.awaitingRequestHead.remove(id) != nil
            self.lock.unlock()
            if stillWaiting {
                self.unregisterConnection(clientConn)
                clientConn.cancel()
            }
        }

        receiveRequestHead(clientConn, accumulated: Data())
    }

    /// Reads until the blank line that ends the request head, however many TCP segments it arrives in.
    private func receiveRequestHead(_ clientConn: NWConnection, accumulated: Data) {
        clientConn.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            guard error == nil, let data = data, !data.isEmpty else {
                self.unregisterConnection(clientConn)
                clientConn.cancel()
                return
            }

            self.touch(clientConn)
            var buffer = accumulated
            buffer.append(data)

            if let terminator = buffer.range(of: Self.headTerminator) {
                self.lock.lock()
                let stillWaiting = self.awaitingRequestHead.remove(ObjectIdentifier(clientConn)) != nil
                self.lock.unlock()
                guard stillWaiting else { return } // already dropped by the head timeout

                let head = Data(buffer[..<terminator.lowerBound])
                let leftover = Data(buffer[terminator.upperBound...])
                self.routeRequest(head: head, leftover: leftover, clientEnded: isComplete, clientConn: clientConn)
            } else if buffer.count > Self.maxRequestHeadBytes {
                self.respondAndClose(clientConn, status: "431 Request Header Fields Too Large")
            } else {
                self.receiveRequestHead(clientConn, accumulated: buffer)
            }
        }
    }

    /// `clientEnded` means the client already sent its end-of-stream along with this data; the connection must not be
    /// read again, only its end passed on.
    private func routeRequest(head: Data, leftover: Data, clientEnded: Bool, clientConn: NWConnection) {
        // ISO Latin-1 maps every byte to one character, so header bytes survive the round trip unchanged.
        let headString = String(data: head, encoding: .isoLatin1) ?? ""
        if headString.hasPrefix("CONNECT ") {
            handleConnectRequest(requestString: headString, leftover: leftover, clientEnded: clientEnded, clientConn: clientConn)
        } else {
            handlePlainHttpRequest(headString: headString, leftover: leftover, clientEnded: clientEnded, clientConn: clientConn)
        }
    }

    public static func isPermittedTarget(resolvedIP: String, targetPort: UInt16, proxyPort: UInt16) -> Bool {
        let cleanIP = resolvedIP.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()

        // 1. Strict loopback guard on proxy port (prevent recursive proxy connection loop / DoS)
        if targetPort == proxyPort, isLocalHostName(cleanIP) {
            return false
        }

        // 2. Block Cloud metadata service & IPv4 Link-Local (SSRF protection)
        // Blocks 169.254.169.254 (AWS/Azure/GCP/OpenStack IMDS), 169.254.170.2 (AWS ECS),
        // all IPv4 link-local (169.254.0.0/16, also written as an IPv4-mapped IPv6 address), and the IPv6 metadata
        // address fd00:ec2::254, whatever their spelling.
        switch IPAddressBytes(cleanIP) {
        case .v4(let bytes):
            if bytes[0] == 169 && bytes[1] == 254 { return false }
        case .v6(let bytes):
            if bytes == IPAddressBytes.ec2MetadataV6 { return false }
        case nil:
            break
        }

        return true
    }

    /// Splits "host", "host:port" or "[v6]:port" into host and port; an unparsable port falls back to `defaultPort`.
    static func parseHostPort(_ value: String, defaultPort: UInt16) -> (host: String, port: UInt16)? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("["), let closingBracket = trimmed.firstIndex(of: "]") {
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closingBracket])
            var port = defaultPort
            let afterBracket = trimmed[closingBracket...]
            if let colonIndex = afterBracket.firstIndex(of: ":") {
                port = UInt16(afterBracket[afterBracket.index(after: colonIndex)...]) ?? defaultPort
            }
            return host.isEmpty ? nil : (host, port)
        }
        let components = trimmed.components(separatedBy: ":")
        let host = components[0]
        let port = components.count > 1 ? (UInt16(components[1]) ?? defaultPort) : defaultPort
        return host.isEmpty ? nil : (host, port)
    }

    /// True for hosts that name this machine, used to refuse requests that would loop back into the proxy.
    /// Addresses are parsed, not compared as text: `::ffff:7f00:1`, `0::0` and `::ffff:0.0.0.0` are this machine too.
    static func isLocalHostName(_ host: String) -> Bool {
        let clean = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
            .components(separatedBy: "%")[0]
        if clean == "localhost" || clean.hasSuffix(".localhost") { return true }
        switch IPAddressBytes(clean) {
        case .v4(let bytes):
            return bytes[0] == 127 || bytes == [0, 0, 0, 0]
        case .v6(let bytes):
            return bytes == IPAddressBytes.loopbackV6 || bytes == [UInt8](repeating: 0, count: 16)
        case nil:
            return false
        }
    }

    // MARK: - HTTPS CONNECT Tunnel Handling

    private func handleConnectRequest(requestString: String, leftover: Data, clientEnded: Bool, clientConn: NWConnection) {
        // Parse host and port from "CONNECT domain.com:443 HTTP/1.1" or "CONNECT [::1]:8080 HTTP/1.1"
        let parts = requestString.components(separatedBy: " ")
        guard parts.count >= 2, let (targetHost, targetPortRaw) = Self.parseHostPort(parts[1], defaultPort: 443) else {
            unregisterConnection(clientConn)
            clientConn.cancel()
            return
        }

        guard let targetPort = NWEndpoint.Port(rawValue: targetPortRaw) else {
            unregisterConnection(clientConn)
            clientConn.cancel()
            return
        }

        // Pre-resolution loop guard: prevent connection to the local proxy itself
        if Self.isLocalHostName(targetHost) && targetPortRaw == self.port {
            unregisterConnection(clientConn)
            clientConn.cancel()
            return
        }

        if blocklist?.isBlocked(host: targetHost) == true {
            Task { @MainActor in
                PrivacyShieldStatistics.shared.recordBlockedRequest(domain: targetHost, port: targetPortRaw, protocolType: "HTTPS")
            }
            respondAndClose(clientConn, status: "403 Forbidden")
            return
        }

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let startTime = Date()
                let resolvedIP = try await self.resolver.resolve(domain: targetHost, provider: self.provider(for: targetHost))
                let elapsedMs = Int(Date().timeIntervalSince(startTime) * 1000)

                if self.refuseIfResolverBlocked(resolvedIP, host: targetHost, port: targetPortRaw, protocolType: "HTTPS", clientConn: clientConn) {
                    return
                }

                // Post-resolution security validation:
                guard Self.isPermittedTarget(resolvedIP: resolvedIP, targetPort: targetPortRaw, proxyPort: self.port) else {
                    NSLog("[PrivacyShield] Prohibited connection to port %d", targetPortRaw)
                    Task { @MainActor in
                        PrivacyShieldStatistics.shared.recordFailedRequest(
                            domain: targetHost,
                            port: targetPortRaw,
                            protocolType: "HTTPS"
                        )
                    }
                    self.respondAndClose(clientConn, status: "403 Forbidden")
                    return
                }

                await MainActor.run {
                    PrivacyShieldStatistics.shared.updateLatency(elapsedMs)
                }

                // Connect to remote destination bypassing system proxies to prevent infinite loop
                let remoteEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(resolvedIP), port: targetPort)
                let remoteConn = NWConnection(to: remoteEndpoint, using: Self.upstreamTCPParameters())
                // Stopped while the name was being resolved: nothing would ever sweep this pair.
                guard self.registerUpstream(remoteConn) else {
                    self.unregisterConnection(clientConn)
                    clientConn.cancel()
                    return
                }

                remoteConn.stateUpdateHandler = { [weak self] state in
                    guard let self = self else { return }
                    if case .ready = state {
                        // Respond 200 Connection Established to client
                        let response = "HTTP/1.1 200 Connection Established\r\n\r\n"
                        clientConn.send(
                            content: response.data(using: .utf8),
                            contentContext: .defaultMessage,
                            isComplete: false,
                            completion: .contentProcessed { [weak self] sendError in
                                if sendError == nil {
                                    self?.beginMangledTunnel(
                                        clientConn: clientConn,
                                        remoteConn: remoteConn,
                                        domain: targetHost,
                                        port: targetPortRaw,
                                        resolvedIP: resolvedIP,
                                        initialPayload: leftover,
                                        clientEnded: clientEnded
                                    )
                                } else {
                                    self?.closePair(clientConn, remoteConn)
                                }
                            }
                        )
                    } else if case .failed = state {
                        // Once data is flowing the pipes end the tunnel themselves, after the bytes already received
                        // from upstream have been written to the client; cancelling here would drop them.
                        if !self.isTunnelStarted(remoteConn) {
                            self.closePair(clientConn, remoteConn)
                        }
                    } else if case .waiting = state, !self.isTunnelStarted(remoteConn) {
                        // Refused, unreachable or timed out: Network.framework would keep retrying while the client
                        // waits with no answer, holding both sockets until the idle sweep.
                        self.failUpstream(remoteConn, client: clientConn)
                    }
                }

                remoteConn.start(queue: self.queue)
            } catch {
                if self.refuseIfResolverBlocked(error, host: targetHost, port: targetPortRaw, protocolType: "HTTPS", clientConn: clientConn) {
                    return
                }
                // Log the error class only: its description can embed the queried hostname.
                NSLog("[PrivacyShield] DoH resolution failed (code %d)", (error as NSError).code)
                Task { @MainActor in
                    PrivacyShieldStatistics.shared.recordFailedRequest(
                        domain: targetHost,
                        port: targetPortRaw,
                        protocolType: "HTTPS"
                    )
                }
                self.respondAndClose(clientConn, status: "502 Bad Gateway")
            }
        }
    }

    // MARK: - Plain HTTP Request Handling (Port 80 / OCSP / Captive / Redirects)

    /// Rewrites a proxy-form request into the origin-form request an origin server expects.
    ///
    /// The upstream connection is dedicated to this one request (`Connection: close`), so a client that reuses its
    /// proxy connection for a different host gets a fresh upstream instead of having its bytes sent to the first host.
    /// Header bytes are preserved exactly and any body bytes already read are appended unchanged.
    static func rewritePlainHttpRequest(headString: String, leftover: Data) -> (host: String, port: UInt16, payload: Data)? {
        let lines = headString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { return nil }

        let method = parts[0]
        let uri = parts[1]
        let version = parts.count > 2 ? parts[2] : "HTTP/1.1"
        let headerLines = lines.dropFirst().filter { !$0.isEmpty }

        func headerName(_ line: String) -> String {
            (line.split(separator: ":", maxSplits: 1).first.map(String.init) ?? "")
                .trimmingCharacters(in: .whitespaces)
                .lowercased()
        }

        var authority: String?
        var originPath = uri
        if uri.lowercased().hasPrefix("http://") {
            let rest = String(uri.dropFirst(7))
            let pathStart = rest.firstIndex(where: { $0 == "/" || $0 == "?" })
            var rawAuthority = pathStart.map { String(rest[..<$0]) } ?? rest
            if let at = rawAuthority.lastIndex(of: "@") {
                rawAuthority = String(rawAuthority[rawAuthority.index(after: at)...])
            }
            authority = rawAuthority
            let path = pathStart.map { String(rest[$0...]) } ?? "/"
            originPath = path.hasPrefix("?") ? "/" + path : path
        } else if let hostLine = headerLines.first(where: { headerName($0) == "host" }) {
            authority = String(hostLine.drop(while: { $0 != ":" }).dropFirst()).trimmingCharacters(in: .whitespaces)
        }

        guard let authority = authority, let target = parseHostPort(authority, defaultPort: 80) else { return nil }

        // An upgraded connection (e.g. WebSocket) is dedicated to its origin anyway, so keep its handshake headers.
        let isUpgrade = headerLines.contains { headerName($0) == "upgrade" }
        let hopByHop: Set<String> = isUpgrade
            ? ["proxy-connection", "proxy-authorization"]
            : ["proxy-connection", "proxy-authorization", "connection", "keep-alive"]

        var forwarded = headerLines.filter { !hopByHop.contains(headerName($0)) }
        if !forwarded.contains(where: { headerName($0) == "host" }) {
            forwarded.insert("Host: \(authority)", at: 0)
        }
        if !isUpgrade {
            forwarded.append("Connection: close")
        }

        let head = ([ "\(method) \(originPath) \(version)" ] + forwarded).joined(separator: "\r\n") + "\r\n\r\n"
        var payload = head.data(using: .isoLatin1) ?? Data(head.utf8)
        payload.append(leftover)
        return (target.host, target.port, payload)
    }

    private func handlePlainHttpRequest(headString: String, leftover: Data, clientEnded: Bool, clientConn: NWConnection) {
        guard let request = Self.rewritePlainHttpRequest(headString: headString, leftover: leftover),
              let nwPort = NWEndpoint.Port(rawValue: request.port) else {
            unregisterConnection(clientConn)
            clientConn.cancel()
            return
        }

        let host = request.host
        let resolvedPort = request.port
        let payload = request.payload

        // Pre-resolution loop guard: prevent connection to the local proxy itself
        if Self.isLocalHostName(host) && resolvedPort == self.port {
            unregisterConnection(clientConn)
            clientConn.cancel()
            return
        }

        if blocklist?.isBlocked(host: host) == true {
            Task { @MainActor in
                PrivacyShieldStatistics.shared.recordBlockedRequest(domain: host, port: resolvedPort, protocolType: "HTTP")
            }
            respondAndClose(clientConn, status: "403 Forbidden")
            return
        }

        Task { [weak self] in
            guard let self = self else { return }
            do {
                let resolvedIP = try await self.resolver.resolve(domain: host, provider: self.provider(for: host))

                if self.refuseIfResolverBlocked(resolvedIP, host: host, port: resolvedPort, protocolType: "HTTP", clientConn: clientConn) {
                    return
                }

                // Post-resolution security validation:
                guard Self.isPermittedTarget(resolvedIP: resolvedIP, targetPort: resolvedPort, proxyPort: self.port) else {
                    NSLog("[PrivacyShield] Prohibited connection to port %d", resolvedPort)
                    Task { @MainActor in
                        PrivacyShieldStatistics.shared.recordFailedRequest(
                            domain: host,
                            port: resolvedPort,
                            protocolType: "HTTP"
                        )
                    }
                    self.respondAndClose(clientConn, status: "403 Forbidden")
                    return
                }

                let remoteEndpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(resolvedIP), port: nwPort)
                let remoteConn = NWConnection(to: remoteEndpoint, using: Self.upstreamTCPParameters())
                // Stopped while the name was being resolved: nothing would ever sweep this pair.
                guard self.registerUpstream(remoteConn) else {
                    self.unregisterConnection(clientConn)
                    clientConn.cancel()
                    return
                }

                remoteConn.stateUpdateHandler = { [weak self] state in
                    guard let self = self else { return }
                    if case .ready = state {
                        remoteConn.send(
                            content: payload,
                            contentContext: .defaultMessage,
                            isComplete: false,
                            completion: .contentProcessed { [weak self] sendError in
                                if sendError == nil {
                                    Task { @MainActor in
                                        PrivacyShieldStatistics.shared.recordProtectedRequest(
                                            domain: host,
                                            bytes: Int64(payload.count),
                                            chunkSize: 0,
                                            port: resolvedPort,
                                            protocolType: "HTTP",
                                            resolvedIP: resolvedIP,
                                            status: .plain
                                        )
                                    }
                                    self?.startPiping(clientConn: clientConn, remoteConn: remoteConn, clientEnded: clientEnded, state: TunnelState())
                                } else {
                                    self?.closePair(clientConn, remoteConn)
                                }
                            }
                        )
                    } else if case .failed = state {
                        // Once data is flowing the pipes end the tunnel themselves, after the bytes already received
                        // from upstream have been written to the client; cancelling here would drop them.
                        if !self.isTunnelStarted(remoteConn) {
                            self.closePair(clientConn, remoteConn)
                        }
                    } else if case .waiting = state, !self.isTunnelStarted(remoteConn) {
                        // Refused, unreachable or timed out: Network.framework would keep retrying while the client
                        // waits with no answer, holding both sockets until the idle sweep.
                        self.failUpstream(remoteConn, client: clientConn)
                    }
                }
                remoteConn.start(queue: self.queue)
            } catch {
                if self.refuseIfResolverBlocked(error, host: host, port: resolvedPort, protocolType: "HTTP", clientConn: clientConn) {
                    return
                }
                NSLog("[PrivacyShield] DoH resolution failed (code %d)", (error as NSError).code)
                Task { @MainActor in
                    PrivacyShieldStatistics.shared.recordFailedRequest(
                        domain: host,
                        port: resolvedPort,
                        protocolType: "HTTP"
                    )
                }
                self.respondAndClose(clientConn, status: "502 Bad Gateway")
            }
        }
    }

    // MARK: - DPI Bypass Mangled Tunnel

    private func beginMangledTunnel(
        clientConn: NWConnection,
        remoteConn: NWConnection,
        domain: String,
        port: UInt16 = 443,
        resolvedIP: String? = nil,
        initialPayload: Data = Data(),
        clientEnded: Bool = false
    ) {
        // Bytes the client sent right behind its CONNECT are already in hand; otherwise wait for the first payload.
        if !initialPayload.isEmpty {
            forwardFirstPayload(initialPayload, clientEnded: clientEnded, clientConn: clientConn, remoteConn: remoteConn, domain: domain, port: port, resolvedIP: resolvedIP)
            return
        }
        if clientEnded {
            closePair(clientConn, remoteConn)
            return
        }

        // Read the first payload from client (TLS ClientHello)
        clientConn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, _ in
            guard let self = self, let data = data, !data.isEmpty else {
                self?.closePair(clientConn, remoteConn)
                return
            }
            self.forwardFirstPayload(data, clientEnded: isComplete, clientConn: clientConn, remoteConn: remoteConn, domain: domain, port: port, resolvedIP: resolvedIP)
        }
    }

    private func forwardFirstPayload(
        _ data: Data,
        clientEnded: Bool,
        clientConn: NWConnection,
        remoteConn: NWConnection,
        domain: String,
        port: UInt16,
        resolvedIP: String?
    ) {
        touch(clientConn)
        let chunkResult = TLSClientHelloChunker.chunkPayload(data)
        let state = TunnelState()

        if chunkResult.isTLSClientHello, let secondChunk = chunkResult.secondChunk {
            // Mangled DPI bypass: send chunk 1, delay, then chunk 2
            remoteConn.send(
                content: chunkResult.firstChunk,
                contentContext: .defaultMessage,
                isComplete: false,
                completion: .contentProcessed { [weak self] firstError in
                    guard let self = self, firstError == nil else {
                        self?.closePair(clientConn, remoteConn)
                        return
                    }

                    // 5ms inter-chunk delay to guarantee separate TCP packet transmission
                    self.queue.asyncAfter(deadline: .now() + 0.005) { [weak self] in
                        remoteConn.send(
                            content: secondChunk,
                            contentContext: .defaultMessage,
                            isComplete: false,
                            completion: .contentProcessed { [weak self] secondError in
                                guard let self = self, secondError == nil else {
                                    self?.closePair(clientConn, remoteConn)
                                    return
                                }

                                Task { @MainActor in
                                    PrivacyShieldStatistics.shared.recordProtectedRequest(
                                        domain: domain,
                                        bytes: Int64(data.count),
                                        chunkSize: chunkResult.firstChunk.count,
                                        port: port,
                                        protocolType: "HTTPS",
                                        resolvedIP: resolvedIP,
                                        status: .shielded
                                    )
                                }

                                // Enter transparent bidirectional streaming
                                self.startPiping(clientConn: clientConn, remoteConn: remoteConn, clientEnded: clientEnded, state: state)
                            }
                        )
                    }
                }
            )
        } else {
            // Non-ClientHello payload: send as-is
            remoteConn.send(
                content: data,
                contentContext: .defaultMessage,
                isComplete: false,
                completion: .contentProcessed { [weak self] sendError in
                    guard let self = self, sendError == nil else {
                        self?.closePair(clientConn, remoteConn)
                        return
                    }
                    Task { @MainActor in
                        PrivacyShieldStatistics.shared.recordProtectedRequest(
                            domain: domain,
                            bytes: Int64(data.count),
                            chunkSize: 0,
                            port: port,
                            protocolType: "HTTPS",
                            resolvedIP: resolvedIP,
                            status: .plain
                        )
                    }
                    self.startPiping(clientConn: clientConn, remoteConn: remoteConn, clientEnded: clientEnded, state: state)
                }
            )
        }
    }

    // MARK: - Bidirectional Streaming Pipe

    /// Starts both directions of a tunnel. A client that already sent its end-of-stream is not read again
    /// (a second read after EOF fails and would tear the tunnel down before the response arrives).
    private func startPiping(clientConn: NWConnection, remoteConn: NWConnection, clientEnded: Bool, state: TunnelState) {
        lock.lock()
        startedTunnels.insert(ObjectIdentifier(remoteConn))
        lock.unlock()
        if clientEnded {
            finishDirection(from: clientConn, to: remoteConn, state: state)
        } else {
            pipe(from: clientConn, to: remoteConn, state: state)
        }
        pipe(from: remoteConn, to: clientConn, state: state)
    }

    /// Counts the directions of one tunnel that have reached end-of-stream.
    private final class TunnelState: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = 0

        /// Records one finished direction; returns `true` once both have finished.
        func finishDirection() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            finished += 1
            return finished >= 2
        }
    }

    private func pipe(from source: NWConnection, to destination: NWConnection, state: TunnelState) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if error != nil {
                self.closePair(source, destination)
                return
            }
            self.touch(source)

            if let data = data, !data.isEmpty {
                destination.send(
                    content: data,
                    contentContext: .defaultMessage,
                    isComplete: false,
                    completion: .contentProcessed { [weak self] sendError in
                        guard let self = self, sendError == nil else {
                            self?.closePair(source, destination)
                            return
                        }
                        self.touch(destination)
                        if isComplete {
                            self.finishDirection(from: source, to: destination, state: state)
                        } else {
                            self.pipe(from: source, to: destination, state: state)
                        }
                    }
                )
            } else if isComplete {
                self.finishDirection(from: source, to: destination, state: state)
            } else {
                self.closePair(source, destination)
            }
        }
    }

    /// Passes end-of-stream to the peer. The opposite direction keeps flowing (half-close) until it ends too,
    /// so a client that finishes sending still receives the whole response.
    private func finishDirection(from source: NWConnection, to destination: NWConnection, state: TunnelState) {
        destination.send(
            content: nil,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] _ in
                if state.finishDirection() {
                    self?.closePair(source, destination)
                }
            }
        )
    }
}

/// A literal IP address as bytes, parsed with `inet_pton`; an IPv4-mapped IPv6 address (`::ffff:a.b.c.d`, however it
/// is written) comes out as the IPv4 address it carries.
enum IPAddressBytes: Equatable {
    case v4([UInt8])
    case v6([UInt8])

    static let loopbackV6: [UInt8] = [UInt8](repeating: 0, count: 15) + [1]
    static let ec2MetadataV6: [UInt8] = [0xfd, 0x00, 0x0e, 0xc2] + [UInt8](repeating: 0, count: 10) + [0x02, 0x54]

    init?(_ text: String) {
        var v4 = in_addr()
        if inet_pton(AF_INET, text, &v4) == 1 {
            self = .v4(withUnsafeBytes(of: &v4) { Array($0) })
            return
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, text, &v6) == 1 else { return nil }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff {
            self = .v4(Array(bytes[12..<16]))
        } else {
            self = .v6(bytes)
        }
    }
}
