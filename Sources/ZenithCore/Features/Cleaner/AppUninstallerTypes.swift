import Foundation
import AppKit
import ZenithFoundation

/// Category of leftover artifacts left behind by macOS applications.
public enum AppLeftoverKind: String, Sendable, CaseIterable, Equatable {
    case appSupport = "Application Support"
    case caches = "Caches"
    case sandboxContainers = "Containers"
    case groupContainers = "Group Containers"
    case preferences = "Preferences"
    case savedState = "Saved Application State"
    case launchAgents = "Launch Agents"
    case logs = "Logs"
    case webKit = "WebKit Data"
    case httpStorages = "HTTP Storages"

    public var systemIcon: String {
        switch self {
        case .appSupport: return "folder.fill"
        case .caches: return "archivebox.fill"
        case .sandboxContainers: return "shippingbox.fill"
        case .groupContainers: return "person.2.fill"
        case .preferences: return "gearshape.fill"
        case .savedState: return "macwindow.on.rectangle"
        case .launchAgents: return "bolt.badge.clock.fill"
        case .logs: return "doc.text.fill"
        case .webKit: return "safari.fill"
        case .httpStorages: return "network"
        }
    }
}

/// Metadata representation of an installed application bundle.
public struct InstalledAppInfo: Identifiable, Sendable, Equatable {
    public let id: String
    public let bundlePath: String
    public let bundleIdentifier: String
    public let displayName: String
    public let version: String
    /// 0 when the app was only listed (`listInstalledApps`): measuring every app would read all of /Applications.
    public let appSizeBytes: Int64
    public let isSystemApp: Bool

    public init(
        id: String? = nil,
        bundlePath: String,
        bundleIdentifier: String,
        displayName: String,
        version: String,
        appSizeBytes: Int64,
        isSystemApp: Bool = false
    ) {
        self.id = id ?? bundleIdentifier
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.version = version
        self.appSizeBytes = appSizeBytes
        self.isSystemApp = isSystemApp
    }
}

/// Concrete leftover file or folder item associated with an application.
public struct AppLeftoverItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let path: String
    public let kind: AppLeftoverKind
    public let sizeBytes: Int64
    /// The entry carries the app's display name, not its bundle identifier. A name is weaker proof of ownership
    /// (two products can share one), so the uninstaller's list leaves these unticked.
    public let matchedByName: Bool
    /// macOS would not let Zenith look inside, so `sizeBytes` is not the real size.
    public let sizeUnknown: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        path: String,
        kind: AppLeftoverKind,
        sizeBytes: Int64,
        matchedByName: Bool = false,
        sizeUnknown: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.matchedByName = matchedByName
        self.sizeUnknown = sizeUnknown
    }
}

/// A comprehensive plan representing an application and all its discoverable disk artifacts.
public struct AppUninstallPlan: Identifiable, Sendable, Equatable {
    public let id: String
    public let app: InstalledAppInfo
    public var leftovers: [AppLeftoverItem]

    public var totalReclaimableBytes: Int64 {
        app.appSizeBytes + leftovers.reduce(0) { $0 + $1.sizeBytes }
    }

    /// The related items by path, the largest first and one per line, for a question asked without a list beside it.
    public var relatedItemsList: String {
        let limit = 6
        var lines = leftovers.sorted { $0.sizeBytes > $1.sizeBytes }.prefix(limit)
            .map { ($0.path as NSString).abbreviatingWithTildeInPath }
        if leftovers.count > limit { lines.append(String(localized: "…and \(leftovers.count - limit) more")) }
        return lines.joined(separator: "\n")
    }

    public init(app: InstalledAppInfo, leftovers: [AppLeftoverItem]) {
        self.id = app.bundleIdentifier.isEmpty ? app.bundlePath : app.bundleIdentifier
        self.app = app
        self.leftovers = leftovers
    }
}

/// Why an app is not offered for uninstalling.
public enum UninstallRefusal: ZenithError, Equatable {
    /// Not a folder ending in `.app`.
    case notAnApp
    /// Lives in a system location or is one of Apple's own apps.
    case partOfMacOS
    /// Zenith does not remove itself.
    case isZenith
    /// The bundle sits inside another app (a helper, a login item).
    case insideAnotherApp
    /// The user's list of protected items cannot be read, so nothing is removed.
    case listUnreadable(CleanerWhitelistService.Problem)
    /// The user's list of protected items names it.
    case onList
    /// No Info.plist with a usable bundle identifier, so nothing can be tied to it safely.
    case unreadable

    package var category: ZenithLog.Category { .cleaner }

    package var code: String {
        switch self {
        case .notAnApp: return "cleaner.refusal.not_an_app"
        case .partOfMacOS: return "cleaner.refusal.part_of_macos"
        case .isZenith: return "cleaner.refusal.is_zenith"
        case .insideAnotherApp: return "cleaner.refusal.inside_another_app"
        case .listUnreadable: return "cleaner.refusal.list_unreadable"
        case .onList: return "cleaner.refusal.on_list"
        case .unreadable: return "cleaner.refusal.unreadable_app"
        }
    }
}

/// How the uninstaller finds out that an app is open, and asks it to quit. Tests pass a fake.
public struct RunningAppControl: Sendable {
    public let isRunning: @Sendable (_ bundleIdentifier: String, _ bundlePath: String) -> Bool
    public let requestQuit: @Sendable (_ bundleIdentifier: String, _ bundlePath: String) -> Void

    public init(
        isRunning: @escaping @Sendable (_ bundleIdentifier: String, _ bundlePath: String) -> Bool,
        requestQuit: @escaping @Sendable (_ bundleIdentifier: String, _ bundlePath: String) -> Void
    ) {
        self.isRunning = isRunning
        self.requestQuit = requestQuit
    }

    /// The copies of this app that are running from this very bundle (a second copy elsewhere is left alone).
    private static func instances(_ bundleIdentifier: String, _ bundlePath: String) -> [NSRunningApplication] {
        guard !bundleIdentifier.isEmpty else { return [] }
        let wanted = URL(fileURLWithPath: bundlePath).resolvingSymlinksInPath().path
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).filter {
            guard let url = $0.bundleURL else { return true }
            return url.resolvingSymlinksInPath().path == wanted
        }
    }

    public static let system = RunningAppControl(
        isRunning: { identifier, path in !instances(identifier, path).isEmpty },
        // `terminate()` is the polite quit: the app may still ask about unsaved documents.
        requestQuit: { identifier, path in instances(identifier, path).forEach { $0.terminate() } }
    )
}

public enum UninstallError: ZenithError, Equatable {
    case protectedSystemApplication
    case cannotUninstallZenith
    /// The user's list of protected items cannot be read. Nothing was removed.
    case listUnreadable(CleanerWhitelistService.Problem)
    /// The user's list of protected items names this app. Nothing was removed.
    case onList(String)
    case appNotFound
    case failedToDelete(String)
    /// The app was asked to quit and is still open. Nothing was removed.
    case appStillRunning(String)
    /// The rest is in the Trash; these stayed where they were.
    case someFailed(names: [String], firstReason: String)

    public var errorDescription: String? {
        switch self {
        case .protectedSystemApplication:
            return String(localized: "Apps that are part of macOS or made by Apple can't be uninstalled here.")
        case .cannotUninstallZenith:
            return String(localized: "Zenith can't uninstall itself. Quit it and move it to the Trash in Finder.")
        case .listUnreadable(let problem):
            return problem.message
        case .onList(let name):
            return String(localized: "\(name) is on your list of protected items, so Zenith won't uninstall it.")
        case .appNotFound:
            return "Application bundle could not be found at the specified path."
        case .failedToDelete(let path):
            return "Failed to remove artifact at \(path)."
        case .appStillRunning(let name):
            return String(localized: "\(name) is still open, so nothing was removed. Quit it, then try again.")
        case .someFailed(let names, let reason):
            let listed = names.prefix(3).joined(separator: ", ")
            return names.count == 1
                ? String(localized: "1 item could not be moved: \(listed). \(reason)")
                : String(localized: "\(names.count) items could not be moved: \(listed). \(reason)")
        }
    }

    package var category: ZenithLog.Category { .cleaner }

    package var code: String {
        switch self {
        case .protectedSystemApplication: return "cleaner.uninstall.system_app"
        case .cannotUninstallZenith: return "cleaner.uninstall.zenith"
        case .listUnreadable: return "cleaner.uninstall.list_unreadable"
        case .onList: return "cleaner.uninstall.on_list"
        case .appNotFound: return "cleaner.uninstall.app_not_found"
        case .failedToDelete: return "cleaner.uninstall.delete_failed"
        case .appStillRunning: return "cleaner.uninstall.app_running"
        case .someFailed: return "cleaner.uninstall.partly_failed"
        }
    }

    package var privateDetail: String? {
        switch self {
        case .onList(let name), .appStillRunning(let name): return name
        case .failedToDelete(let path): return path
        case .someFailed(let names, let reason): return "\(names.joined(separator: ", ")): \(reason)"
        case .listUnreadable(let problem): return problem.location
        case .protectedSystemApplication, .cannotUninstallZenith, .appNotFound: return nil
        }
    }
}
