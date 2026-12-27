import Foundation
import ZenithFoundation

/// Service providing deep application analysis, leftover artifact discovery,
/// and safe uninstallation for Zenith.
///
/// What it will remove is deliberately narrow:
///   - never an app in a system location, one of Apple's (`com.apple.*`), or Zenith itself;
///   - leftovers only as direct children of the usual `~/Library` folders, named after the app's bundle identifier
///     (or, flagged `matchedByName`, its display name), and never anything macOS owns (`isSafeLeftoverPath`);
///   - `uninstall` looks the leftovers up again, so a stale or hand-made list cannot reach anything else;
///   - the app goes first: if macOS refuses to move it, nothing else is touched.
public final class AppUninstallerService: Sendable {
    public static let shared = AppUninstallerService()

    // SAFETY: only FileManager's methods are called and no delegate is set, so it may be used from any thread.
    nonisolated(unsafe) let fileManager: FileManager
    let homeDirectory: String
    let applicationDirectories: [String]
    let ownBundleIdentifier: String?
    let ownBundlePath: String?
    let trashMover: TrashMover
    let runCommand: SystemCommandRunner
    let runningApps: RunningAppControl
    let quitTimeout: TimeInterval
    let whitelist: CleanerWhitelistService
    let recordHistory: @Sendable (_ operation: String, _ bytes: Int64, _ items: Int) -> Void

    /// - Parameters:
    ///   - homeDirectory: Whose `Library` holds the leftovers; tests pass a throwaway one.
    ///   - applicationDirectories: Where installed apps are listed from (default `/Applications` and `~/Applications`).
    ///   - ownBundleIdentifier, ownBundlePath: The running app, which is never offered.
    ///   - trashMover: How an item reaches the Trash (retried through Finder where macOS refuses the app).
    ///   - runCommand: Runs `launchctl` for the app's launch agents.
    ///   - runningApps: Whether the app is open, and asking it to quit.
    ///   - quitTimeout: How long an open app gets to quit before the uninstall gives up without removing anything.
    ///   - whitelist: The user's list of things to keep.
    ///   - recordHistory: Where a finished uninstall is noted (the Command Hub's "freed so far").
    public init(
        fileManager: FileManager = .default,
        homeDirectory: String = NSHomeDirectory(),
        applicationDirectories: [String]? = nil,
        ownBundleIdentifier: String? = Bundle.main.bundleIdentifier,
        ownBundlePath: String? = Bundle.main.bundlePath,
        trashMover: TrashMover = .system,
        runCommand: @escaping SystemCommandRunner = SystemCommand.processRunner,
        runningApps: RunningAppControl = .system,
        quitTimeout: TimeInterval = 5,
        whitelist: CleanerWhitelistService = .shared,
        recordHistory: @escaping @Sendable (_ operation: String, _ bytes: Int64, _ items: Int) -> Void = { operation, bytes, items in
            SystemCleaningHistoryTracker.shared.record(operationName: operation, bytesFreed: bytes, itemCount: items)
        }
    ) {
        self.fileManager = fileManager
        self.homeDirectory = (homeDirectory as NSString).standardizingPath
        self.applicationDirectories = applicationDirectories ?? ["/Applications", "\(homeDirectory)/Applications"]
        self.ownBundleIdentifier = ownBundleIdentifier
        self.ownBundlePath = ownBundlePath
        self.trashMover = trashMover
        self.runCommand = runCommand
        self.runningApps = runningApps
        self.quitTimeout = quitTimeout
        self.whitelist = whitelist
        self.recordHistory = recordHistory
    }

    // MARK: - App Scanning

    /// The apps that can be uninstalled, by name, without their sizes (see `InstalledAppInfo.appSizeBytes`).
    /// Looks in `applicationDirectories` and in plain folders one level down (`/Applications/Setapp/…`).
    public func listInstalledApps() -> [InstalledAppInfo] {
        var apps: [InstalledAppInfo] = []
        var seen = Set<String>()
        for path in applicationDirectories.flatMap({ appBundles(in: $0) }) {
            guard seen.insert((path as NSString).standardizingPath).inserted,
                  case .success(let info) = eligibility(ofAppAt: path, measuringSize: false) else { continue }
            apps.append(info)
        }
        return apps.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// The app bundles in a folder and in the plain folders one level below it. Links are left out.
    private func appBundles(in directory: String, depth: Int = 0) -> [String] {
        guard let contents = try? fileManager.contentsOfDirectory(atPath: directory) else { return [] }
        var paths: [String] = []
        for name in contents where !name.hasPrefix(".") {
            let path = "\(directory)/\(name)"
            guard !isSymbolicLink(path) else { continue }
            if name.lowercased().hasSuffix(".app") {
                paths.append(path)
            } else if depth < 1 {
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
                paths += appBundles(in: path, depth: depth + 1)
            }
        }
        return paths
    }

    /// Whether another copy with the same identifier is in `applicationDirectories`: the files in ~/Library are then
    /// that copy's too. Every bundle there counts, also one that may not be uninstalled (on the list of protected items).
    func isAnotherCopyInstalled(of app: InstalledAppInfo) -> Bool {
        let ownPath = (app.bundlePath as NSString).standardizingPath
        return applicationDirectories.flatMap { appBundles(in: $0) }.contains { path in
            (path as NSString).standardizingPath != ownPath
                && readAppInfo(atPath: path, measuringSize: false)?.bundleIdentifier
                    .caseInsensitiveCompare(app.bundleIdentifier) == .orderedSame
        }
    }

    /// Whether the app at `path` may be uninstalled, and if so what it is.
    public func eligibility(ofAppAt path: String, measuringSize: Bool = true) -> Result<InstalledAppInfo, UninstallRefusal> {
        let canonical = (path as NSString).standardizingPath
        var isDirectory: ObjCBool = false
        guard canonical.lowercased().hasSuffix(".app"),
              fileManager.fileExists(atPath: canonical, isDirectory: &isDirectory), isDirectory.boolValue,
              !isSymbolicLink(canonical) else { return .failure(.notAnApp) }

        // A bundle inside another bundle is that app's helper: removing it breaks the outer app.
        let parents = (canonical as NSString).deletingLastPathComponent.lowercased()
        guard !parents.split(separator: "/").contains(where: { $0.hasSuffix(".app") }) else { return .failure(.insideAnotherApp) }

        guard !isSystemPath(canonical) else { return .failure(.partOfMacOS) }
        guard let info = readAppInfo(atPath: canonical, measuringSize: false),
              CleanerWhitelistService.isUsableBundleIdentifier(info.bundleIdentifier) else { return .failure(.unreadable) }
        guard !isProtectedAppleBundle(info.bundleIdentifier) else { return .failure(.partOfMacOS) }
        guard !isZenith(bundleIdentifier: info.bundleIdentifier, path: canonical) else { return .failure(.isZenith) }
        if let problem = whitelist.problem { return .failure(.listUnreadable(problem)) }
        guard !whitelist.protectsApp(at: canonical, identifier: info.bundleIdentifier) else { return .failure(.onList) }

        guard measuringSize else { return .success(info) }
        return .success(InstalledAppInfo(
            bundlePath: info.bundlePath,
            bundleIdentifier: info.bundleIdentifier,
            displayName: info.displayName,
            version: info.version,
            appSizeBytes: calculateSize(of: canonical),
            isSystemApp: false
        ))
    }

    /// Scans standard application directories (/Applications and ~/Applications)
    /// and returns metadata, with sizes, for user-uninstallable apps.
    public func scanInstalledApps(customDirectory: String? = nil) -> [InstalledAppInfo] {
        let dirsToScan = customDirectory.map { [$0] } ?? applicationDirectories

        var apps: [InstalledAppInfo] = []
        for dir in dirsToScan {
            guard let contents = try? fileManager.contentsOfDirectory(atPath: dir) else { continue }
            for item in contents where item.hasSuffix(".app") {
                let fullPath = "\(dir)/\(item)"
                if let info = parseAppInfo(atPath: fullPath), !info.isSystemApp {
                    apps.append(info)
                }
            }
        }
        return apps.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    /// Parses an application bundle Info.plist to extract name, bundle ID, version, and size.
    public func parseAppInfo(atPath path: String) -> InstalledAppInfo? {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        if let info = readAppInfo(atPath: path, measuringSize: true) { return info }

        // Fallback for simple/un-bundled test folders
        let fallbackName = (path as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
        return InstalledAppInfo(
            bundlePath: path,
            bundleIdentifier: "com.unknown.\(fallbackName.lowercased())",
            displayName: fallbackName,
            version: "1.0",
            appSizeBytes: calculateSize(of: path),
            isSystemApp: isSystemPath(path)
        )
    }

    /// What the bundle's Info.plist says, or `nil` when there is none to read.
    private func readAppInfo(atPath path: String, measuringSize: Bool) -> InstalledAppInfo? {
        let plistPath = "\(path)/Contents/Info.plist"
        guard let plistData = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            return nil
        }

        let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let bundleId = (plist["CFBundleIdentifier"] as? String) ?? ""
        let name = [plist["CFBundleDisplayName"] as? String, plist["CFBundleName"] as? String]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? fileName
        let version = (plist["CFBundleShortVersionString"] as? String)
            ?? (plist["CFBundleVersion"] as? String)
            ?? "1.0"

        return InstalledAppInfo(
            bundlePath: path,
            bundleIdentifier: bundleId,
            displayName: name,
            version: version,
            appSizeBytes: measuringSize ? calculateSize(of: path) : 0,
            isSystemApp: isSystemPath(path) || isProtectedAppleBundle(bundleId)
        )
    }

    // MARK: - Safety Validations

    public func isProtectedAppleBundle(_ bundleId: String) -> Bool {
        // System Apple apps cannot be uninstalled
        bundleId.lowercased().hasPrefix("com.apple.")
    }

    public func isSystemPath(_ path: String) -> Bool {
        let canonical = (path as NSString).standardizingPath
        if canonical.hasPrefix("/System") ||
           canonical.hasPrefix("/usr") ||
           canonical.hasPrefix("/bin") ||
           canonical.hasPrefix("/sbin") ||
           canonical == "/Applications" ||
           canonical == "/Library" {
            return true
        }
        return false
    }

    func isZenith(bundleIdentifier: String, path: String) -> Bool {
        if let own = ownBundleIdentifier, !own.isEmpty, own.lowercased() == bundleIdentifier.lowercased() { return true }
        if let own = ownBundlePath, !own.isEmpty {
            return URL(fileURLWithPath: own).resolvingSymlinksInPath().path == URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        }
        return false
    }

    // MARK: - Helpers

    func isSymbolicLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    /// Everything a removal takes with it: hidden files and the inside of bundles count, symbolic links do not.
    public func calculateSize(of path: String) -> Int64 {
        SystemJunkScanner.calculateSize(of: path, fileManager: fileManager)
    }
}
