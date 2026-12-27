import Foundation
import Network
import Synchronization

extension NWConnection: ProxyConnection {}

extension ProxyConnectionRegistry {
    /// Answers the client with a bare status line, then lets the connection go.
    func respondAndClose(_ client: NWConnection, status: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        client.send(
            content: Data(response.utf8),
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { [weak self] _ in
                self?.close(client)
            }
        )
    }
}

/// One client and its destination: connects upstream, opens the way (splitting the TLS ClientHello) and relays both
/// directions until both have ended.
final class ProxyTunnel: Sendable {
    /// Seconds an upstream connection may take to be established before the client is told 502.
    static let upstreamConnectTimeout = 20

    private let client: NWConnection
    private let upstream: NWConnection
    private let request: HTTPProxyRequest
    private let resolvedIP: String
    private let clientEnded: Bool
    private let registry: ProxyConnectionRegistry
    private let queue: DispatchQueue
    private let recorder: any ProxyTrafficRecorder
    /// Directions that have reached end-of-stream.
    private let finishedDirections = Mutex(0)

    init(
        client: NWConnection,
        upstream: NWConnection,
        request: HTTPProxyRequest,
        resolvedIP: String,
        clientEnded: Bool,
        registry: ProxyConnectionRegistry,
        queue: DispatchQueue,
        recorder: any ProxyTrafficRecorder
    ) {
        self.client = client
        self.upstream = upstream
        self.request = request
        self.resolvedIP = resolvedIP
        self.clientEnded = clientEnded
        self.registry = registry
        self.queue = queue
        self.recorder = recorder
    }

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

    func start() {
        upstream.stateUpdateHandler = { state in
            switch state {
            case .ready:
                self.open()
            case .failed:
                // Once data is flowing the pipes end the tunnel themselves, after the bytes already received
                // from upstream have been written to the client; cancelling here would drop them.
                if !self.registry.isTunnelStarted(self.upstream) {
                    self.close()
                }
            case .waiting:
                // Refused, unreachable or timed out: Network.framework would keep retrying while the client
                // waits with no answer, holding both sockets until the idle sweep.
                if !self.registry.isTunnelStarted(self.upstream) {
                    self.fail()
                }
            case .cancelled:
                // The handler and the tunnel hold each other.
                self.upstream.stateUpdateHandler = nil
            default:
                break
            }
        }
        upstream.start(queue: queue)
    }

    private func close() {
        registry.close(client, upstream)
    }

    /// The destination could not be reached: drop the upstream and tell the client 502 instead of leaving it waiting.
    private func fail() {
        upstream.stateUpdateHandler = nil
        registry.close(upstream)
        registry.respondAndClose(client, status: "502 Bad Gateway")
    }

    /// The destination is connected.
    private func open() {
        switch request.kind {
        case .tunnel(let leftover):
            // Respond 200 Connection Established to client
            send(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), to: client) {
                self.sendFirstPayload(leftover)
            }
        case .forward(let payload):
            send(payload, to: upstream) {
                self.record(bytes: payload.count, chunkSize: 0, status: .plain)
                self.startPiping(clientEnded: self.clientEnded)
            }
        }
    }

    /// Sends part of a stream; a failed send ends the tunnel.
    private func send(_ data: Data, to connection: NWConnection, then next: @escaping @Sendable () -> Void) {
        connection.send(
            content: data,
            contentContext: .defaultMessage,
            isComplete: false,
            completion: .contentProcessed { error in
                if error == nil {
                    next()
                } else {
                    self.close()
                }
            }
        )
    }

    // MARK: - DPI Bypass Mangled Tunnel

    private func sendFirstPayload(_ leftover: Data) {
        // Bytes the client sent right behind its CONNECT are already in hand; otherwise wait for the first payload.
        if !leftover.isEmpty {
            forwardFirstPayload(leftover, clientEnded: clientEnded)
            return
        }
        if clientEnded {
            close()
            return
        }

        // Read the first payload from client (TLS ClientHello)
        client.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, isComplete, _ in
            guard let data = data, !data.isEmpty else {
                self.close()
                return
            }
            self.forwardFirstPayload(data, clientEnded: isComplete)
        }
    }

    private func forwardFirstPayload(_ data: Data, clientEnded: Bool) {
        registry.touch(client)
        let chunkResult = TLSClientHelloChunker.chunkPayload(data)

        if chunkResult.isTLSClientHello, let secondChunk = chunkResult.secondChunk {
            // Mangled DPI bypass: send chunk 1, delay, then chunk 2
            send(chunkResult.firstChunk, to: upstream) {
                // 5ms inter-chunk delay to guarantee separate TCP packet transmission
                self.queue.asyncAfter(deadline: .now() + 0.005) {
                    self.send(secondChunk, to: self.upstream) {
                        self.record(bytes: data.count, chunkSize: chunkResult.firstChunk.count, status: .shielded)
                        // Enter transparent bidirectional streaming
                        self.startPiping(clientEnded: clientEnded)
                    }
                }
            }
        } else {
            // Non-ClientHello payload: send as-is
            send(data, to: upstream) {
                self.record(bytes: data.count, chunkSize: 0, status: .plain)
                self.startPiping(clientEnded: clientEnded)
            }
        }
    }

    private func record(bytes: Int, chunkSize: Int, status: PrivacyRequestStatus) {
        recorder.recordProtectedRequest(
            domain: request.host,
            bytes: Int64(bytes),
            chunkSize: chunkSize,
            port: request.port,
            protocolType: request.protocolLabel,
            resolvedIP: resolvedIP,
            status: status
        )
    }

    // MARK: - Bidirectional Streaming Pipe

    /// Starts both directions of a tunnel. A client that already sent its end-of-stream is not read again
    /// (a second read after EOF fails and would tear the tunnel down before the response arrives).
    private func startPiping(clientEnded: Bool) {
        registry.markTunnelStarted(upstream)
        if clientEnded {
            finishDirection(from: client, to: upstream)
        } else {
            pipe(from: client, to: upstream)
        }
        pipe(from: upstream, to: client)
    }

    private func pipe(from source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            if error != nil {
                self.close()
                return
            }
            self.registry.touch(source)

            if let data = data, !data.isEmpty {
                self.send(data, to: destination) {
                    self.registry.touch(destination)
                    if isComplete {
                        self.finishDirection(from: source, to: destination)
                    } else {
                        self.pipe(from: source, to: destination)
                    }
                }
            } else if isComplete {
                self.finishDirection(from: source, to: destination)
            } else {
                self.close()
            }
        }
    }

    /// Passes end-of-stream to the peer. The opposite direction keeps flowing (half-close) until it ends too,
    /// so a client that finishes sending still receives the whole response.
    private func finishDirection(from source: NWConnection, to destination: NWConnection) {
        destination.send(
            content: nil,
            contentContext: .finalMessage,
            isComplete: true,
            completion: .contentProcessed { _ in
                let bothFinished = self.finishedDirections.withLock { finished in
                    finished += 1
                    return finished >= 2
                }
                if bothFinished {
                    self.close()
                }
            }
        )
    }
}
