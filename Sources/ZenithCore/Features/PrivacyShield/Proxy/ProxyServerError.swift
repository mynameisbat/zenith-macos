import Foundation
import ZenithFoundation

/// Why the proxy could not be started, or stopped working.
enum ProxyServerError: ZenithError, Equatable {
    case invalidPort(UInt16)
    case listenerNotReady(port: UInt16)
    case listenerFailed(detail: String)

    var category: ZenithLog.Category { .privacyShield }

    var code: String {
        switch self {
        case .invalidPort: return "proxy.invalid_port"
        case .listenerNotReady: return "proxy.listener_not_ready"
        case .listenerFailed: return "proxy.listener_failed"
        }
    }

    var privateDetail: String? {
        if case .listenerFailed(let detail) = self { return detail }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .invalidPort(let port): return "Invalid port \(port)"
        case .listenerNotReady(let port): return "Proxy listener did not become ready on port \(port)"
        case .listenerFailed: return "Proxy listener failed"
        }
    }
}
