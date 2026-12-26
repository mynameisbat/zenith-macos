import Foundation

/// What the tracker blocklist and the chosen resolver say about a host.
struct ProxyAccessPolicy: Sendable {
    let provider: DoHProvider
    let blocklist: TrackerBlocklist?

    /// The resolver to ask for `host`: a name on the never-block list skips a resolver that filters ads itself.
    func resolvingProvider(for host: String) -> DoHProvider {
        if blocklist?.isNeverBlocked(host: host) == true {
            return provider.neverBlockResolver
        }
        return provider
    }

    /// Refused before any lookup is made: the host is on the blocklist.
    func isListed(_ host: String) -> Bool {
        blocklist?.isBlocked(host: host) == true
    }

    /// A filtering resolver (AdGuard DNS, NextDNS) answers an ad or tracker name with 0.0.0.0 / ::. That is a block,
    /// answered and counted like one of the list's; connecting there would reach this Mac itself.
    func isBlockingAnswer(_ address: String) -> Bool {
        DoHResolver.isBlockingAnswer(address)
    }

    /// A filtering resolver in NXDOMAIN mode answers a blocked name with no address. From a resolver that filters, that
    /// is taken as a block (403, counted as blocked); from any other resolver it stays a failed lookup (502). A name
    /// that really does not exist is then also counted as blocked: the resolver's answer cannot tell the two apart.
    func isBlockingFailure(_ error: Error, host: String) -> Bool {
        DoHResolver.isNoAddressError(error) && resolvingProvider(for: host).blocksAdsItself
    }
}
