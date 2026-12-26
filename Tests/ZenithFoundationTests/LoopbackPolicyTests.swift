import Testing
import ZenithFoundation

@Suite("Loopback policy")
struct LoopbackPolicyTests {
    @Test("Addresses are parsed to bytes, mapped IPv4 as IPv4")
    func parsing() {
        #expect(IPAddressBytes("169.254.169.254") == .v4([169, 254, 169, 254]))
        #expect(IPAddressBytes("::ffff:a9fe:a9fe") == .v4([169, 254, 169, 254]))
        #expect(IPAddressBytes("::1") == .v6(IPAddressBytes.loopbackV6))
        #expect(IPAddressBytes("FD00:EC2::254") == .v6(IPAddressBytes.ec2MetadataV6))
        #expect(IPAddressBytes("example.com") == nil)
        #expect(IPAddressBytes("127.evil.example") == nil)
    }

    @Test("Names and addresses of this Mac", arguments: [
        "localhost", "LocalHost", "a.localhost", "127.0.0.1", "127.9.8.7", "0.0.0.0", "::1", "[::1]", "0::0",
        "::1%lo0", "::ffff:127.0.0.1", "::ffff:7f00:1", "::ffff:0.0.0.0"
    ])
    func local(host: String) {
        #expect(LoopbackPolicy.isLocalHostName(host))
    }

    @Test("Other names and addresses", arguments: [
        "example.com", "localhost.example.com", "127.evil.example", "128.0.0.1", "10.0.0.1", "::2", "fe80::1%lo0", ""
    ])
    func remote(host: String) {
        #expect(!LoopbackPolicy.isLocalHostName(host))
    }

    @Test("Peers on this Mac are served", arguments: [
        "127.0.0.1", "127.1.2.3", "::1", "::1%lo0", "127.0.0.1%lo0", "localhost", "::ffff:127.0.0.1", "::FFFF:127.0.0.2"
    ])
    func peer(host: String) {
        #expect(LoopbackPolicy.isLoopbackPeer(host))
    }

    @Test("Everyone else is refused", arguments: [
        "127.evil.example", "::ffff:127.evil.example", "a.localhost", "0.0.0.0", "::", "192.168.1.2", "::ffff:10.0.0.1",
        "fe80::1%en0", ""
    ])
    func stranger(host: String) {
        #expect(!LoopbackPolicy.isLoopbackPeer(host))
    }
}
