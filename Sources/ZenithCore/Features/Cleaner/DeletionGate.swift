import Foundation

/// Decides what Cleaner may delete. It only reads: the lists of places and names below, and through `FileSystem` what is
/// on disk. (Standardising a path is Foundation's own, which also looks at the disk to shorten `/private`.)
public struct DeletionGate: Sendable {
    /// What the decisions read from the machine. Tests pass their own.
    public struct FileSystem: Sendable {
        var resolvingSymlinks: @Sendable (URL) -> URL
        /// `nil` when nothing is there.
        var attributes: @Sendable (String) -> [FileAttributeKey: Any]?
        var directoryContents: @Sendable (String) -> [String]?
        var temporaryDirectory: @Sendable () -> String
        var now: @Sendable () -> Date

        public static let live = FileSystem(
            resolvingSymlinks: { $0.resolvingSymlinksInPath() },
            attributes: { try? FileManager.default.attributesOfItem(atPath: $0) },
            directoryContents: { try? FileManager.default.contentsOfDirectory(atPath: $0) },
            temporaryDirectory: { NSTemporaryDirectory() },
            now: { Date() }
        )
    }

    private let fileSystem: FileSystem

    public init(fileSystem: FileSystem = .live) {
        self.fileSystem = fileSystem
    }

    /// How long a partial download must have been untouched to count as abandoned.
    static let abandonedDownloadAge: TimeInterval = 24 * 60 * 60

    // MARK: - Safe Boundaries & Bundle Protection (CRIT-02, CRIT-03, HIGH-10)

    /// Blacklisted macOS protected system bundles that should never have caches deleted (HIGH-10).
    public static let protectedBundleIdentifiers: Set<String> = [
        "com.apple.safari",
        "com.apple.cloudkit",
        "com.apple.akd",
        "com.apple.spotlight",
        "com.apple.addressbook",
        "com.apple.mail",
        "com.apple.passbook",
        "com.apple.preferences",
        "com.apple.keychainaccess",
        "com.apple.security",
        "com.apple.icloud",
        "com.apple.iclouddrive",
        "com.apple.homed",
        "com.apple.homekit",
        "com.apple.identityservicesd",
        "com.apple.coreservices"
    ]

    /// Caches in `~/Library/Caches` that hold more than rebuildable scratch data, or that macOS manages itself.
    /// Apple's own caches (`com.apple.*`) are left to the system, apart from Xcode's; apps that keep offline media or
    /// sync files may keep content there that would have to be downloaded again (or, for a sync client, might be waiting
    /// to upload).
    public static func isDataBearingCache(named name: String) -> Bool {
        let lower = name.lowercased()
        if lower.hasPrefix("com.apple.") {
            return !appleCachesSafeToClean.contains(lower)
        }
        return dataBearingCacheMarkers.contains { lower.contains($0) }
    }

    /// The folders inside a JetBrains IDE's cache folder (`~/Library/Caches/JetBrains/<IDE>/`) that the IDE rebuilds.
    /// The rest of that folder is not scratch: `LocalHistory` and `fileHistory` are the IDE's Local History (every
    /// edit, recoverable from nowhere else), and nothing else there is offered.
    static let jetBrainsRebuildableFolders: [String] = ["caches", "index", "tmp", "vcs-log"]

    /// Whether a path under `~/Library/Caches/JetBrains` may go: only a rebuildable folder of an IDE, or something in one.
    static func isRemovableJetBrainsCache(relativeComponents components: [Substring]) -> Bool {
        components.count >= 3 && jetBrainsRebuildableFolders.contains(String(components[2]))
    }

    private static let appleCachesSafeToClean: Set<String> = ["com.apple.dt.xcode", "com.apple.dt.instruments"]
    private static let dataBearingCacheMarkers = [
        "spotify", "tidal", "deezer", "plex", "audible", "kindle",
        "dropbox", "drivefs", "google drive", "onedrive", "nextcloud", "owncloud", "pcloud", "megasync", "syncthing",
        "resilio", "icloud"
    ]

    /// Helper to determine if a bundle identifier or directory name corresponds to a protected system bundle.
    public static func isProtectedBundle(nameOrPath: String) -> Bool {
        // Explicitly allow ephemeral Mail Downloads attachment cache while preserving all mailboxes
        if nameOrPath.contains("/Containers/com.apple.mail/Data/Library/Mail Downloads") {
            return false
        }

        let components = URL(fileURLWithPath: nameOrPath).pathComponents.map { $0.lowercased() }
        for comp in components {
            for bundle in protectedBundleIdentifiers {
                if comp == bundle || comp.hasPrefix(bundle + ".") {
                    return true
                }
            }
        }
        let lower = nameOrPath.lowercased()
        for bundle in protectedBundleIdentifiers {
            if lower == bundle || lower.hasPrefix(bundle + ".") {
                return true
            }
        }
        return false
    }

    /// Folders whose *entries* may be deleted (each cache inside `~/Library/Caches`, each build in DerivedData…), but
    /// never the folder itself.
    func containerRoots(home: String) -> [String] {
        [
            "\(home)/Library/Caches",
            "\(home)/Library/Developer/Xcode/DerivedData",
            "\(home)/Library/Developer/Xcode/iOS DeviceSupport",
            "\(home)/Library/Logs",
            "\(home)/Library/Saved Application State",
            "\(home)/Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
            "\(home)/.Trash",
            "\(home)/Downloads",
            fileSystem.temporaryDirectory()
        ].map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    }

    /// Exactly the cache folders the scan offers, which may be deleted whole or in part. The gate used to allow all of
    /// `~/.cargo`, `~/.android`, `~/.gradle`, `~/.cache` and `~/Library/Developer/CoreSimulator`, which also hold
    /// things that are not cache: Cargo's installed tools, emulator images, Gradle distributions, downloaded models.
    static func itemRoots(home: String) -> [String] {
        [
            "\(home)/Library/Developer/CoreSimulator/Caches",
            "\(home)/Library/pnpm/store",
            "\(home)/Library/iTunes/iPhone Software Updates",
            "\(home)/Library/iTunes/iPad Software Updates",
            "\(home)/Library/Application Support/Cursor/Cache",
            "\(home)/.npm/_cacache",
            "\(home)/.pnpm-store",
            "\(home)/.bun/install/cache",
            "\(home)/.cache/uv",
            "\(home)/.cargo/registry/cache",
            "\(home)/.cargo/git/db",
            "\(home)/.gradle/caches",
            "\(home)/.android/cache",
            "\(home)/go/pkg/mod/cache"
        ].map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    }

    /// Canonical safe directory roots where deletions are allowed.
    public func safeDirectoryRoots(home: String) -> [String] {
        containerRoots(home: home) + Self.itemRoots(home: home)
    }

    /// User and system roots that must NEVER be deleted.
    public static func protectedRoots(home: String) -> Set<String> {
        Set([
            home,
            "\(home)/Library",
            "\(home)/Documents",
            "\(home)/Desktop",
            "\(home)/Downloads",
            "/",
            "/System",
            "/Library",
            "/Applications",
            "/Users",
            "/bin",
            "/usr",
            "/private",
            "/var",
            "/etc"
        ].map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    }

    /// Whether something wrote to the item at `path` within `abandonedDownloadAge`; false when nothing is there.
    /// Safari's `.download` is a folder, and writing to the file in it leaves the folder's own date alone.
    func wasRecentlyWritten(_ path: String) -> Bool {
        guard let attributes = fileSystem.attributes(path) else { return false }
        var dates = [attributes[.modificationDate] as? Date]
        if attributes[.type] as? FileAttributeType == .typeDirectory {
            for name in fileSystem.directoryContents(path) ?? [] {
                dates.append(fileSystem.attributes("\(path)/\(name)")?[.modificationDate] as? Date)
            }
        }
        guard let newest = dates.compactMap({ $0 }).max() else { return false }
        return fileSystem.now().timeIntervalSince(newest) <= Self.abandonedDownloadAge
    }

    /// True when the item's parent directory really is where its path says, relative to the (possibly symlinked) root.
    /// The root itself may be a symlink, as when `~/.cache` lives on another drive; a symlinked directory below it may not.
    func staysInsideRootPhysically(candidate: String, root: String) -> Bool {
        let relativeParents = candidate.dropFirst(root.hasSuffix("/") ? root.count : root.count + 1)
            .split(separator: "/")
            .dropLast()
        var expected = fileSystem.resolvingSymlinks(URL(fileURLWithPath: root))
        for component in relativeParents {
            expected.appendPathComponent(String(component))
        }
        let actualParent = fileSystem.resolvingSymlinks(URL(fileURLWithPath: candidate).deletingLastPathComponent())
        return actualParent.path == expected.path
    }

    /// Validates whether a candidate path is safe for deletion (CRIT-02, CRIT-03, HIGH-10).
    /// Standardizes relative segments with standardizedFileURL.
    /// CRITICAL: Does NOT call resolvingSymlinksInPath() to prevent symlink traversal attacks.
    public func isPathSafeForDeletion(
        _ path: String,
        home rawHome: String = FileManager.default.homeDirectoryForCurrentUser.path,
        whitelist: CleanerWhitelistService = .shared
    ) -> Bool {
        // Foundation can shorten /private/tmp to /tmp only for existing items.
        // Normalize the trusted home first so missing children use the same prefix.
        let home = URL(fileURLWithPath: rawHome).standardizedFileURL.path
        let anchored = path.hasPrefix(rawHome + "/") ? home + path.dropFirst(rawHome.count) : path
        let candidate = URL(fileURLWithPath: anchored).standardizedFileURL.path

        let roots = Self.protectedRoots(home: home)
        if roots.contains(candidate) {
            return false
        }

        // Exactly one of the cache folders the scan offers (or inside one), or inside a container (never the container
        // itself). The specific folders are tried first: the temporary folder is a container too, and a test's whole
        // home directory lives inside it.
        let root: String
        if let item = Self.itemRoots(home: home).first(where: { candidate == $0 || candidate.hasPrefix($0 + "/") }) {
            root = item
        } else if let container = containerRoots(home: home).first(where: { candidate.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") && candidate != $0 }) {
            root = container
        } else {
            return false
        }

        // Docker Desktop keeps every image, container and named volume in its VM disk under here. It is user data.
        if candidate.contains("/Containers/com.docker.docker/") {
            return false
        }

        let cachesPrefix = "\(home)/Library/Caches/"
        if candidate.hasPrefix(cachesPrefix),
           let cacheName = candidate.dropFirst(cachesPrefix.count).split(separator: "/").first,
           Self.isDataBearingCache(named: String(cacheName)) {
            return false
        }
        if candidate.hasPrefix(cachesPrefix) {
            let components = candidate.dropFirst(cachesPrefix.count).split(separator: "/")
            if components.first.map({ $0.caseInsensitiveCompare("JetBrains") == .orderedSame }) == true,
               !Self.isRemovableJetBrainsCache(relativeComponents: components) {
                return false
            }
        }

        // A symlink between the root and the item would send the deletion somewhere the lexical check never saw.
        // (An item that is the root itself has nothing between them; cleaning treats a link there as a link.)
        guard candidate == root || staysInsideRootPhysically(candidate: candidate, root: root) else {
            return false
        }

        // Special protection for ~/Downloads: only allow deletion of partial/incomplete downloads (*.download, *.crdownload, *.part)
        let downloadsPrefix = "\(home)/Downloads/"
        if candidate.hasPrefix(downloadsPrefix) {
            let ext = (candidate as NSString).pathExtension.lowercased()
            guard ["download", "crdownload", "part"].contains(ext) else {
                return false
            }
            // The scan saw it abandoned, but it may have been resumed since.
            if wasRecentlyWritten(candidate) {
                return false
            }
        }

        // Apple Neural Engine (ANE) compiled model cache protection (prevents CPU spikes & background model re-compilation)
        if candidate.contains("com.apple.e5rt.e5bundlecache") {
            return false
        }

        // Steam & Epic Games installed game libraries protection (prevent deleting heavy game files)
        if candidate.contains("/Steam/steamapps") || candidate.contains("/Epic Games") {
            return false
        }

        // User Custom & Statutory Whitelist
        if whitelist.protectsRemoval(of: candidate) {
            return false
        }

        // Must not be a protected system bundle (HIGH-10)
        if Self.isProtectedBundle(nameOrPath: candidate) {
            return false
        }

        return true
    }
}
