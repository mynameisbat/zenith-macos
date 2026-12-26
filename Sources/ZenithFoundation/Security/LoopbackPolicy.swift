import Foundation

/// What counts as this Mac, for the local proxy: which targets would loop back and which clients it serves.
package enum LoopbackPolicy {
    /// True for hosts that name this machine, used to refuse requests that would loop back into the proxy.
    /// Addresses are parsed, not compared as text: `::ffff:7f00:1`, `0::0` and `::ffff:0.0.0.0` are this machine too.
    package static func isLocalHostName(_ host: String) -> Bool {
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

    /// True for a client that connected from this Mac. Stricter than `isLocalHostName`: the unspecified address and
    /// `*.localhost` names are no peers, and a name that merely starts like a loopback address is refused.
    package static func isLoopbackPeer(_ host: String) -> Bool {
        let clean = host.components(separatedBy: "%")[0].lowercased()
        if clean == "localhost" { return true }
        switch IPAddressBytes(clean) {
        case .v4(let bytes):
            return bytes[0] == 127
        case .v6(let bytes):
            return bytes == IPAddressBytes.loopbackV6
        case nil:
            return false
        }
    }
}
