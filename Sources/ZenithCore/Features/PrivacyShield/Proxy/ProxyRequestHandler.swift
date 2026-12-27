import Foundation
import Network
import ZenithFoundation

/// Takes a client from its accepted connection to a destination: reads the request head, decides whether the
/// destination may be reached, resolves it and hands both sides to a `ProxyTunnel`.
final class ProxyRequestHandler: Sendable {
    private let queue: DispatchQueue
    private let registry: ProxyConnectionRegistry
    private let settings: ProxySettings
    private let listener: ProxyListener
    private let recorder: any ProxyTrafficRecorder

    init(
        queue: DispatchQueue,
        registry: ProxyConnectionRegistry,
        settings: ProxySettings,
        listener: ProxyListener,
        recorder: any ProxyTrafficRecorder
    ) {
        self.queue = queue
        self.registry = registry
        self.settings = settings
        self.listener = listener
        self.recorder = recorder
    }

    func accept(_ client: NWConnection) {
        let limit = settings.current.maxConnections
        guard registry.count < limit else {
            ZenithLog.logger(.privacyShield).notice("Rejecting connection: \(limit, privacy: .public) open connections")
            client.cancel()
            return
        }
        guard registry.register(client, awaitingRequestHead: true) else {
            client.cancel()
            return
        }
        client.start(queue: queue)

        // A client that never finishes its request must not hold a connection slot forever.
        queue.asyncAfter(deadline: .now() + settings.current.requestHeaderTimeout) { [registry] in
            registry.expireRequestHead(client)
        }

        receiveRequestHead(client, accumulated: RequestHeadBuffer())
    }

    private func receiveRequestHead(_ client: NWConnection, accumulated: RequestHeadBuffer) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            guard error == nil, let data = data, !data.isEmpty else {
                self.registry.close(client)
                return
            }

            self.registry.touch(client)
            var buffer = accumulated
            switch buffer.append(data) {
            case .complete(let head, let leftover):
                guard self.registry.claimRequestHead(client) else { return } // already dropped by the head timeout
                guard let request = HTTPProxyRequest(head: head, leftover: leftover) else {
                    self.registry.close(client)
                    return
                }
                // `isComplete`: the client already sent its end-of-stream along with this data; the connection must not
                // be read again, only its end passed on.
                self.route(request, clientEnded: isComplete, client: client)
            case .tooLarge:
                self.registry.respondAndClose(client, status: "431 Request Header Fields Too Large")
            case .needMore:
                self.receiveRequestHead(client, accumulated: buffer)
            }
        }
    }

    private func route(_ request: HTTPProxyRequest, clientEnded: Bool, client: NWConnection) {
        guard let targetPort = NWEndpoint.Port(rawValue: request.port) else {
            registry.close(client)
            return
        }

        // Pre-resolution loop guard: prevent connection to the local proxy itself
        if ProxyTargetPolicy.isSelfLoop(host: request.host, port: request.port, proxyPort: listener.port) {
            registry.close(client)
            return
        }

        if settings.current.accessPolicy.isListed(request.host) {
            refuseAsBlocked(request, client: client)
            return
        }

        Task { [weak self] in
            await self?.connect(request, port: targetPort, clientEnded: clientEnded, client: client)
        }
    }

    private func connect(_ request: HTTPProxyRequest, port: NWEndpoint.Port, clientEnded: Bool, client: NWConnection) async {
        do {
            let startTime = Date()
            let current = settings.current
            let resolvedIP = try await current.resolver.resolve(
                domain: request.host,
                provider: current.accessPolicy.resolvingProvider(for: request.host)
            )
            let elapsedMs = Int(Date().timeIntervalSince(startTime) * 1000)

            if settings.current.accessPolicy.isBlockingAnswer(resolvedIP) {
                refuseAsBlocked(request, client: client)
                return
            }

            // Post-resolution security validation:
            guard ProxyTargetPolicy.isPermittedTarget(resolvedIP: resolvedIP, targetPort: request.port, proxyPort: listener.port) else {
                ZenithLog.logger(.privacyShield).notice("Prohibited connection to port \(request.port, privacy: .public)")
                recordFailure(request)
                registry.respondAndClose(client, status: "403 Forbidden")
                return
            }

            if request.measuresLatency {
                await recorder.updateLatency(elapsedMs)
            }

            // Connect to remote destination bypassing system proxies to prevent infinite loop
            let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(resolvedIP), port: port)
            let upstream = NWConnection(to: endpoint, using: ProxyTunnel.upstreamTCPParameters())
            // Stopped while the name was being resolved: nothing would ever sweep this pair.
            guard registry.register(upstream) else {
                upstream.cancel()
                registry.close(client)
                return
            }

            ProxyTunnel(
                client: client,
                upstream: upstream,
                request: request,
                resolvedIP: resolvedIP,
                clientEnded: clientEnded,
                registry: registry,
                queue: queue,
                recorder: recorder
            ).start()
        } catch {
            if settings.current.accessPolicy.isBlockingFailure(error, host: request.host) {
                refuseAsBlocked(request, client: client)
                return
            }
            // Log the error class only: its description can embed the queried hostname.
            let code = (error as NSError).code
            ZenithLog.logger(.privacyShield).error("DoH resolution failed (code \(code, privacy: .public))")
            recordFailure(request)
            registry.respondAndClose(client, status: "502 Bad Gateway")
        }
    }

    private func refuseAsBlocked(_ request: HTTPProxyRequest, client: NWConnection) {
        recorder.recordBlockedRequest(domain: request.host, port: request.port, protocolType: request.protocolLabel)
        registry.respondAndClose(client, status: "403 Forbidden")
    }

    private func recordFailure(_ request: HTTPProxyRequest) {
        recorder.recordFailedRequest(domain: request.host, port: request.port, protocolType: request.protocolLabel)
    }
}
