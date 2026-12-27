import Foundation
import ZenithFoundation

/// Where the proxy refuses to connect: back into itself, and to link-local or cloud metadata addresses.
enum ProxyTargetPolicy {
    /// The pre-resolution loop guard: a request that names this Mac on the proxy's own port.
    static func isSelfLoop(host: String, port: UInt16, proxyPort: UInt16) -> Bool {
        port == proxyPort && LoopbackPolicy.isLocalHostName(host)
    }

    /// The check on the address a name resolved to.
    static func isPermittedTarget(resolvedIP: String, targetPort: UInt16, proxyPort: UInt16) -> Bool {
        let cleanIP = resolvedIP.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()

        // 1. Strict loopback guard on proxy port (prevent recursive proxy connection loop / DoS)
        if isSelfLoop(host: cleanIP, port: targetPort, proxyPort: proxyPort) {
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
}
