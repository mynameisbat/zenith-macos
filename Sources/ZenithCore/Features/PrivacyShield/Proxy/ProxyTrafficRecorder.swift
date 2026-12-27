import Foundation

/// Where the proxy reports what it did with each request. Called from the proxy's connection threads.
public protocol ProxyTrafficRecorder: Sendable {
    func recordProtectedRequest(
        domain: String,
        bytes: Int64,
        chunkSize: Int,
        port: UInt16,
        protocolType: String,
        resolvedIP: String?,
        status: PrivacyRequestStatus
    )
    func recordBlockedRequest(domain: String, port: UInt16, protocolType: String)
    func recordFailedRequest(domain: String, port: UInt16, protocolType: String)
    /// Returns once the latency is stored, so it is in place before the connection goes on.
    func updateLatency(_ ms: Int) async
}

/// Forwards to the shared statistics on the main actor.
public struct LiveProxyTrafficRecorder: ProxyTrafficRecorder {
    public init() {}

    public func recordProtectedRequest(
        domain: String,
        bytes: Int64,
        chunkSize: Int,
        port: UInt16,
        protocolType: String,
        resolvedIP: String?,
        status: PrivacyRequestStatus
    ) {
        Task { @MainActor in
            PrivacyShieldStatistics.shared.recordProtectedRequest(
                domain: domain,
                bytes: bytes,
                chunkSize: chunkSize,
                port: port,
                protocolType: protocolType,
                resolvedIP: resolvedIP,
                status: status
            )
        }
    }

    public func recordBlockedRequest(domain: String, port: UInt16, protocolType: String) {
        Task { @MainActor in
            PrivacyShieldStatistics.shared.recordBlockedRequest(domain: domain, port: port, protocolType: protocolType)
        }
    }

    public func recordFailedRequest(domain: String, port: UInt16, protocolType: String) {
        Task { @MainActor in
            PrivacyShieldStatistics.shared.recordFailedRequest(domain: domain, port: port, protocolType: protocolType)
        }
    }

    public func updateLatency(_ ms: Int) async {
        await MainActor.run {
            PrivacyShieldStatistics.shared.updateLatency(ms)
        }
    }
}
