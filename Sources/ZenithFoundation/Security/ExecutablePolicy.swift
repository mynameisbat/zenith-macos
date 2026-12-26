import Foundation

package enum ExecutablePolicyError: ZenithError, Equatable {
    case notAbsolute(path: String)
    case parentReference(path: String)
    case notListed(path: String)

    package var category: ZenithLog.Category { .security }

    package var code: String {
        switch self {
        case .notAbsolute: return "security.executable_not_absolute"
        case .parentReference: return "security.executable_parent_reference"
        case .notListed: return "security.executable_not_listed"
        }
    }

    package var privateDetail: String? {
        switch self {
        case .notAbsolute(let path), .parentReference(let path), .notListed(let path): return path
        }
    }

    package var errorDescription: String? { String(localized: "Zenith is not allowed to run this program.") }
}

/// Which programs Zenith may start: exact absolute paths, no prefixes. Symlinks are not resolved, so the path asked
/// for is the path compared. Only the program is checked, not its arguments (`/usr/bin/env` and `/bin/sh` run
/// whatever their arguments name).
package struct ExecutablePolicy: Sendable {
    package let allowedPaths: Set<String>

    package init(allowedPaths: Set<String>) {
        self.allowedPaths = allowedPaths
    }

    /// Every program the app starts today.
    package static let standard = ExecutablePolicy(allowedPaths: [
        // Shells and interpreters
        "/bin/sh", "/usr/bin/env", "/usr/bin/perl", "/usr/bin/osascript",
        // Homebrew (Apple silicon, Intel)
        "/opt/homebrew/bin/brew", "/usr/local/bin/brew",
        // Network
        "/usr/sbin/networksetup", "/sbin/route", "/usr/sbin/lsof",
        // Processes and services
        "/bin/ps", "/usr/bin/killall", "/bin/launchctl",
        // Disk images, apps and files
        "/usr/bin/hdiutil", "/usr/bin/codesign", "/usr/bin/lipo", "/usr/bin/git", "/usr/bin/tmutil",
        // Settings and caches
        "/usr/bin/defaults", "/usr/bin/qlmanage", "/usr/bin/dscacheutil",
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    ])

    package func validate(_ path: String) throws(ExecutablePolicyError) {
        guard path.hasPrefix("/") else { throw .notAbsolute(path: path) }
        guard !path.split(separator: "/").contains("..") else { throw .parentReference(path: path) }
        guard allowedPaths.contains(path) else { throw .notListed(path: path) }
    }

    /// `validate` for a runner: a refused path is logged and answered with false.
    package func permits(_ path: String) -> Bool {
        do {
            try validate(path)
            return true
        } catch {
            ErrorReporter.shared.report(error, operation: "start program", category: .security, presentation: .logOnly)
            return false
        }
    }
}
