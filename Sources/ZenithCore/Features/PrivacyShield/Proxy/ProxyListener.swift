import Foundation
import Network
import Synchronization
import ZenithFoundation

/// The life of the `NWListener` on 127.0.0.1: binding, readiness, replacement, and which port it got.
final class ProxyListener: Sendable {
    private struct State {
        var listener: NWListener?
        var isRunning = false
        var hasBeenReady = false
        /// When a listener was last cancelled (stop or replace), for `awaitReady`'s rebind retry.
        var lastCancel: Date?
        var port: UInt16 = 8080
        var onUnexpectedStop: (@Sendable () -> Void)?
    }

    typealias Transition = @Sendable (Result<Void, Error>) -> Void

    /// The only address the proxy listens on.
    static let loopbackHost: NWEndpoint.Host = "127.0.0.1"

    /// Seconds after cancelling a listener during which "address in use" is taken to be that listener's socket.
    static let rebindGracePeriod: TimeInterval = 1.5

    private let state = Mutex(State())
    private let queue: DispatchQueue

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    var isRunning: Bool { state.withLock { $0.isRunning } }

    var port: UInt16 {
        get { state.withLock { $0.port } }
        set { state.withLock { $0.port = newValue } }
    }

    var onUnexpectedStop: (@Sendable () -> Void)? {
        get { state.withLock { $0.onUnexpectedStop } }
        set { state.withLock { $0.onUnexpectedStop = newValue } }
    }

    /// TCP for both sides of the relay, with Nagle's algorithm off. The proxy forwards small writes as they come (the
    /// CONNECT reply, the ClientHello in two pieces for the anti-DPI split); with Nagle on, the second piece waited
    /// for the server's delayed ACK, which added 80–200 ms to every new HTTPS connection through the shield.
    static func relayTCPParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        return NWParameters(tls: nil, tcp: tcp)
    }

    static func isAddressInUse(_ error: Error) -> Bool {
        if case .posix(let code) = error as? NWError { return code == .EADDRINUSE }
        return (error as NSError).domain == NSPOSIXErrorDomain && (error as NSError).code == Int(EADDRINUSE)
    }

    // MARK: - Start and stop

    /// Starts listening, unless a listener is running already. Binding completes asynchronously.
    /// - Parameters:
    ///   - prepare: Runs once it is known that a listener will be made.
    ///   - willAccept: Runs when the listener exists and before it can accept anything.
    ///   - onConnection: A client on this Mac connected.
    ///   - onFailure: The listener failed on its own; stop the server.
    ///   - onTransition: Hears that the listener became ready, or ended.
    func start(
        port: UInt16,
        prepare: () -> Void,
        willAccept: () -> Void,
        onConnection: @escaping @Sendable (NWConnection) -> Void,
        onFailure: @escaping @Sendable () -> Void,
        onTransition: Transition?
    ) throws {
        let alreadyRunning = state.withLock { state in
            if state.isRunning { return true }
            state.port = port
            state.hasBeenReady = false
            return false
        }
        if alreadyRunning {
            onTransition?(.success(()))
            return
        }
        prepare()

        let parameters = Self.relayTCPParameters()
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ProxyServerError.invalidPort(port)
        }
        // Bound to the loopback address itself: an interface type alone left the socket on `*:port` (lsof showed it),
        // reachable on the LAN address and refused only afterwards by the check below.
        parameters.requiredLocalEndpoint = .hostPort(host: Self.loopbackHost, port: nwPort)

        let newListener = try NWListener(using: parameters)
        newListener.newConnectionHandler = { connection in
            guard case let .hostPort(remoteHost, _) = connection.endpoint else {
                connection.cancel()
                return
            }
            let host = "\(remoteHost)".components(separatedBy: "%")[0].lowercased()
            guard LoopbackPolicy.isLoopbackPeer(host) else {
                ZenithLog.logger(.privacyShield).error("Rejecting unauthorized non-loopback connection from \(host, privacy: .private)")
                connection.cancel()
                return
            }
            onConnection(connection)
        }
        newListener.stateUpdateHandler = { [weak self, weak newListener] listenerState in
            self?.listener(newListener, requestedPort: port, didChange: listenerState, onFailure: onFailure, onTransition: onTransition)
        }

        // Record the listener before starting it, so a bind failure reported on `queue` can always find and stop it.
        let replaced = state.withLock { state in
            let replaced = state.listener
            state.listener = newListener
            state.isRunning = true
            if replaced != nil { state.lastCancel = Date() }
            return replaced
        }
        // Only one listener at a time: one left behind would keep accepting on the port after "off".
        replaced?.cancel()
        // After recording it: a `stop()` that comes in between then finds this listener. The other way round it would close
        // the registry and leave a listener that accepts clients only to turn every one of them away.
        willAccept()
        newListener.start(queue: queue)
    }

    private func listener(
        _ listener: NWListener?,
        requestedPort: UInt16,
        didChange listenerState: NWListener.State,
        onFailure: @Sendable () -> Void,
        onTransition: Transition?
    ) {
        let assignedPort = listener?.port?.rawValue
        // A listener that has been replaced (stopped, then started again quickly) reports `.cancelled` late; it must
        // not mark the new one as stopped, or the next start would create a second listener and lose this one.
        let (isCurrent, wasAccepting, onUnexpectedStop) = state.withLock { state in
            guard let listener, state.listener === listener else {
                return (false, false, nil as (@Sendable () -> Void)?)
            }
            switch listenerState {
            case .ready:
                // Port zero requests an ephemeral loopback endpoint. Publish its
                // actual port under the same lock before resuming the starter.
                if requestedPort == 0, let assignedPort {
                    state.port = assignedPort
                }
                state.isRunning = true
                state.hasBeenReady = true
            case .cancelled:
                state.isRunning = false
            default:
                break
            }
            return (true, state.hasBeenReady, state.onUnexpectedStop)
        }

        switch listenerState {
        case .ready:
            if isCurrent {
                onTransition?(.success(()))
            } else {
                listener?.cancel()
            }
        case .failed(let error):
            if isCurrent {
                ErrorReporter.shared.report(
                    ProxyServerError.listenerFailed(detail: "\(error)"), operation: "Proxy listener",
                    category: .privacyShield, presentation: .logOnly
                )
                onFailure()
            }
            onTransition?(.failure(error))   // a start still waiting for this listener hears that it ended
            if isCurrent, wasAccepting {
                onUnexpectedStop?()
            }
        case .cancelled:
            onTransition?(.failure(CancellationError()))
        default:
            break
        }
    }

    /// Stops accepting new connections.
    func cancel() {
        let current = state.withLock { state in
            let current = state.listener
            state.listener = nil
            state.isRunning = false
            if current != nil { state.lastCancel = Date() }
            return current
        }
        current?.cancel()
    }

    // MARK: - Readiness

    private var recentlyCancelled: Bool {
        let last = state.withLock { $0.lastCancel }
        return last.map { Date().timeIntervalSince($0) < Self.rebindGracePeriod } ?? false
    }

    /// Runs `start` and returns only once its listener is bound and accepting connections. When it fails, or takes
    /// longer than `timeout`, `abort` stops the server and the error is thrown.
    func awaitReady(
        port: UInt16,
        timeout: TimeInterval,
        start: (@escaping Transition) throws -> Void,
        abort: () -> Void
    ) async throws {
        // A listener cancelled a moment ago (off, then on again at once) still holds the port until Network.framework
        // has closed its socket, and binding then fails with "address in use". Only in that case, try again briefly;
        // a port another process holds still fails at once.
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            do {
                try await awaitReadyOnce(port: port, timeout: max(deadline.timeIntervalSinceNow, 0.1), start: start, abort: abort)
                return
            } catch where Self.isAddressInUse(error) && recentlyCancelled && Date() < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func awaitReadyOnce(
        port: UInt16,
        timeout: TimeInterval,
        start: (@escaping Transition) throws -> Void,
        abort: () -> Void
    ) async throws {
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let gate = ReadinessGate(continuation)
                do {
                    try start { gate.resolve($0) }
                } catch {
                    gate.resolve(.failure(error))
                    return
                }
                queue.asyncAfter(deadline: .now() + timeout) {
                    gate.resolve(.failure(ProxyServerError.listenerNotReady(port: port)))
                }
            }
        } catch {
            abort()
            throw error
        }
    }
}

/// Resumes its continuation exactly once, whichever of ready / failed / timeout arrives first.
private final class ReadinessGate: Sendable {
    private let continuation: Mutex<CheckedContinuation<Void, Error>?>

    init(_ continuation: CheckedContinuation<Void, Error>) {
        self.continuation = Mutex(continuation)
    }

    func resolve(_ result: Result<Void, Error>) {
        let pending = continuation.withLock { continuation in
            let pending = continuation
            continuation = nil
            return pending
        }
        pending?.resume(with: result)
    }
}
