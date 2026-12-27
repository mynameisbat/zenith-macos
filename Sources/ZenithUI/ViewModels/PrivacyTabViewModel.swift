import Foundation
import Observation

@MainActor
@Observable
public final class PrivacyTabViewModel {
    public static let shared = PrivacyTabViewModel()

    public enum ProviderType: String, CaseIterable, Identifiable {
        case cloudflare = "Cloudflare (1.1.1.1)"
        case adguard = "AdGuard DNS"
        case google = "Google Public DNS"
        case quad9 = "Quad9 (9.9.9.9)"
        case nextdns = "NextDNS"
        case custom = "Custom DoH"

        public var id: String { rawValue }

        /// The name shown in the menu.
        public var title: String {
            self == .custom ? String(localized: "Custom DoH") : rawValue
        }
    }

    public var selectedProviderType: ProviderType = .cloudflare
    public var nextDNSProfileID: String = ""
    public var customURLString: String = "https://dns.quad9.net/dns-query"
    public var customBootstrapIP: String = ""
    public var newBlockedDomain: String = ""
    public var newAllowedDomain: String = ""
    /// The last thing the tracker-blocking card has to say about what the user did (a rejected name, an import result).
    public var trackerMessage: String? = nil
    /// Why the typed resolver was not applied, when it was not.
    public var providerMessage: String? = nil

    public init() {}
}
