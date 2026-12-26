import Darwin

/// A literal IP address as bytes. An IPv4-mapped IPv6 address (`::ffff:a.b.c.d`) counts as the IPv4 address it names.
package enum IPAddressBytes: Equatable, Sendable {
    case v4([UInt8])
    case v6([UInt8])

    package static let loopbackV6: [UInt8] = [UInt8](repeating: 0, count: 15) + [1]
    package static let ec2MetadataV6: [UInt8] = [0xfd, 0x00, 0x0e, 0xc2] + [UInt8](repeating: 0, count: 10) + [0x02, 0x54]

    package init?(_ text: String) {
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
