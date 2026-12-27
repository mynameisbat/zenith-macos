import Foundation
import ZenithFoundation

/// Normalized status enumeration for login item registration.
public enum LaunchAtLoginStatus: String, Sendable, Equatable, Hashable, Codable {
    case enabled
    case notRegistered
    case requiresApproval
    case notFound
}

/// Errors thrown by launch-at-login operations.
public enum LaunchAtLoginError: Error, Equatable, ZenithError {
    case requiresApproval
    case notFound
    case systemError(String)
    case registrationFailed(String)
    case unsupportedOS

    public var errorDescription: String? {
        switch self {
        case .requiresApproval:
            return String(localized: "Zenith requires user approval in macOS System Settings > Login Items to launch at login.")
        case .notFound:
            return String(localized: "Application bundle could not be found for login item registration.")
        case .systemError(let message):
            return String(localized: "Failed to update launch at login status: \(message)")
        case .registrationFailed(let message):
            return String(localized: "Registration failed: \(message)")
        case .unsupportedOS:
            return String(localized: "SMAppService is only supported on macOS 13 or later")
        }
    }

    package var category: ZenithLog.Category { .settings }

    package var code: String {
        switch self {
        case .requiresApproval: return "launch_at_login.requires_approval"
        case .notFound: return "launch_at_login.not_found"
        case .systemError: return "launch_at_login.system_error"
        case .registrationFailed: return "launch_at_login.registration_failed"
        case .unsupportedOS: return "launch_at_login.unsupported_os"
        }
    }

    package var privateDetail: String? {
        switch self {
        case .systemError(let message), .registrationFailed(let message): return message
        default: return nil
        }
    }
}

/// Protocol abstracting system login item registration and status checking.
public protocol LaunchAtLoginServiceProtocol: Sendable {
    /// Whether the application is currently registered to launch at login.
    var isEnabled: Bool { get }

    /// Detailed status of the login service (enabled, requiresApproval, notRegistered, notFound).
    var status: LaunchAtLoginStatus { get }

    /// Registers the application to launch automatically at login.
    func enable() throws

    /// Unregisters the application from launching at login.
    func disable() throws
}
