import Foundation
import Testing

@testable import ZenithCore

@Suite("Proxy target and access policies")
struct ProxyPolicyTests {
    @Test("PPL-01: The self-loop guard needs both a name of this Mac and the proxy's own port")
    func selfLoop() {
        for host in ["localhost", "app.localhost", "127.0.0.1", "[::1]", "0.0.0.0"] {
            #expect(ProxyTargetPolicy.isSelfLoop(host: host, port: 8080, proxyPort: 8080), "\(host)")
            #expect(!ProxyTargetPolicy.isSelfLoop(host: host, port: 3000, proxyPort: 8080), "\(host)")
        }
        #expect(!ProxyTargetPolicy.isSelfLoop(host: "example.com", port: 8080, proxyPort: 8080))
    }

    @Test("PPL-02: Metadata addresses are refused on any port, ordinary ones are not")
    func targets() {
        #expect(!ProxyTargetPolicy.isPermittedTarget(resolvedIP: "169.254.169.254", targetPort: 1, proxyPort: 8080))
        #expect(ProxyTargetPolicy.isPermittedTarget(resolvedIP: "192.168.1.1", targetPort: 80, proxyPort: 8080))
    }

    @Test("PPL-03: A listed host is refused; a never-blocked one is asked of the unfiltered resolver")
    func listedAndNeverBlocked() {
        let list = TrackerBlocklist(blocked: ["ads.example"], allowed: ["shop.example"])
        let policy = ProxyAccessPolicy(provider: .adguard, blocklist: list)
        #expect(policy.isListed("x.ads.example"))
        #expect(!policy.isListed("news.example"))
        #expect(policy.resolvingProvider(for: "pay.shop.example") == DoHProvider.adguard.neverBlockResolver)
        #expect(policy.resolvingProvider(for: "news.example") == .adguard)

        let bare = ProxyAccessPolicy(provider: .adguard, blocklist: nil)
        #expect(!bare.isListed("x.ads.example"))
        #expect(bare.resolvingProvider(for: "pay.shop.example") == .adguard)
    }

    @Test("PPL-04: No address is a block only from a resolver that filters, and never for a never-blocked name")
    func blockingAnswers() {
        let list = TrackerBlocklist(blocked: [], allowed: ["shop.example"])
        let filtering = ProxyAccessPolicy(provider: .adguard, blocklist: list)
        let plain = ProxyAccessPolicy(provider: .cloudflare, blocklist: list)
        let missing = DoHResolverError.noAddress(domain: "a.example")

        #expect(filtering.isBlockingAnswer("0.0.0.0") && filtering.isBlockingAnswer("::"))
        #expect(!filtering.isBlockingAnswer("1.1.1.1"))
        #expect(filtering.isBlockingFailure(missing, host: "a.example"))
        #expect(!filtering.isBlockingFailure(missing, host: "shop.example"))
        #expect(!filtering.isBlockingFailure(URLError(.timedOut), host: "a.example"))
        #expect(!plain.isBlockingFailure(missing, host: "a.example"))
    }

    @Test("PPL-05: Errors keep their messages and carry a stable code")
    func errors() {
        #expect(ProxyServerError.invalidPort(8080).localizedDescription == "Invalid port 8080")
        #expect(ProxyServerError.listenerNotReady(port: 8080).localizedDescription
            == "Proxy listener did not become ready on port 8080")
        let missing = DoHResolverError.noAddress(domain: "a.example")
        #expect(missing.localizedDescription == "No IPv4 or IPv6 address found for domain a.example")
        #expect((missing as NSError).code == 404)
        #expect(missing.code == "doh.no_address" && missing.privateDetail == "a.example")
    }
}
