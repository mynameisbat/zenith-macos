import Foundation
import ZenithFoundation

extension AppUninstallerService {
    // MARK: - Leftover Artifact Discovery

    /// Analyzes an application bundle and scans all standard user Library folders
    /// for associated state, caches, preferences, containers, and daemons.
    public func analyzeApp(atPath path: String, homeDirectory: String? = nil) -> AppUninstallPlan? {
        guard let appInfo = parseAppInfo(atPath: path) else { return nil }
        let leftovers = scanLeftovers(for: appInfo, home: homeDirectory ?? self.homeDirectory)
        return AppUninstallPlan(app: appInfo, leftovers: leftovers)
    }

    /// The plan for an app dropped on the island shelf, which is removed without a list to untick.
    ///
    /// Stricter than `analyzeApp`: the bundle must pass `eligibility` (no symlink, helper inside another app,
    /// missing bundle identifier, Apple app or Zenith), only leftovers tied to it by bundle identifier are kept
    /// (a display-name match is a guess), and when another copy with the same identifier is installed in
    /// `applicationDirectories` there are no leftovers at all: that data belongs to the copy that stays.
    public func shelfUninstallPlan(atPath path: String) -> Result<AppUninstallPlan, UninstallRefusal> {
        let info: InstalledAppInfo
        switch eligibility(ofAppAt: path) {
        case .failure(let refusal): return .failure(refusal)
        case .success(let eligible): info = eligible
        }
        let leftovers = isAnotherCopyInstalled(of: info) ? [] : scanLeftovers(for: info).filter { !$0.matchedByName }
        return .success(AppUninstallPlan(app: info, leftovers: leftovers))
    }

    /// Discovers all leftover files and folders matching the app name or bundle identifier, with their sizes.
    public func scanLeftovers(for app: InstalledAppInfo, home: String? = nil) -> [AppLeftoverItem] {
        leftoverCandidates(for: app, home: home ?? homeDirectory).map {
            AppLeftoverItem(
                name: $0.name,
                path: $0.path,
                kind: $0.kind,
                sizeBytes: calculateSize(of: $0.path),
                matchedByName: $0.matchedByName,
                sizeUnknown: !FolderAccess.isFullyReadable(URL(fileURLWithPath: $0.path), fileManager: fileManager)
            )
        }
    }

    struct LeftoverCandidate {
        let name: String
        let path: String
        let kind: AppLeftoverKind
        let matchedByName: Bool
    }

    /// Where this app's leftovers are, without measuring them. Every candidate is a direct child of one of the
    /// folders below and passes `isSafeLeftoverPath`, so the list is exactly what an uninstall may remove.
    func leftoverCandidates(for app: InstalledAppInfo, home rawHome: String) -> [LeftoverCandidate] {
        let home = (rawHome as NSString).standardizingPath
        let library = "\(home)/Library"
        // A name taken from an Info.plist is untrusted: "../Fonts" must not walk out of the folder it is looked up in.
        let trimmedId = app.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleId = CleanerWhitelistService.isUsableBundleIdentifier(trimmedId) ? trimmedId : ""
        let trimmedName = app.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let appName = Self.isUsableEntryName(trimmedName) ? trimmedName : ""

        var found: [LeftoverCandidate] = []
        var seen = Set<String>()

        func add(_ name: String, in base: String, kind: AppLeftoverKind, byName: Bool = false) {
            let path = "\(base)/\(name)"
            let canonical = (path as NSString).standardizingPath
            guard (canonical as NSString).deletingLastPathComponent == (base as NSString).standardizingPath,
                  fileManager.fileExists(atPath: path),
                  isSafeLeftoverPath(canonical, home: home),
                  seen.insert(canonical.lowercased()).inserted else { return }
            found.append(LeftoverCandidate(name: name, path: path, kind: kind, matchedByName: byName))
        }

        /// Entries of `base` whose name is the identifier, alone or as whole dot-separated components.
        func addEntries(in base: String, kind: AppLeftoverKind, where matches: (String) -> Bool) {
            guard !bundleId.isEmpty, let entries = try? fileManager.contentsOfDirectory(atPath: base) else { return }
            for entry in entries.sorted() where matches(entry) { add(entry, in: base, kind: kind) }
        }

        func addByIdentifierThenName(in base: String, kind: AppLeftoverKind) {
            if !bundleId.isEmpty { add(bundleId, in: base, kind: kind) }
            if !appName.isEmpty, appName.lowercased() != bundleId.lowercased() { add(appName, in: base, kind: kind, byName: true) }
        }

        addByIdentifierThenName(in: "\(library)/Application Support", kind: .appSupport)
        addByIdentifierThenName(in: "\(library)/Caches", kind: .caches)
        if !bundleId.isEmpty {
            add(bundleId, in: "\(library)/Containers", kind: .sandboxContainers)
        }
        // Shared containers: by bundle identifier only. A display name ("Notes", "Mail") is too common a word to
        // decide that a shared container belongs to this app.
        addEntries(in: "\(library)/Group Containers", kind: .groupContainers) {
            CleanerWhitelistService.entryName($0, containsIdentifier: bundleId)
        }
        if !bundleId.isEmpty {
            add("\(bundleId).plist", in: "\(library)/Preferences", kind: .preferences)
        }
        addEntries(in: "\(library)/Preferences/ByHost", kind: .preferences) {
            Self.entryName($0, startsWithIdentifier: bundleId)
        }
        if !bundleId.isEmpty {
            add("\(bundleId).savedState", in: "\(library)/Saved Application State", kind: .savedState)
            add(bundleId, in: "\(library)/WebKit", kind: .webKit)
            add(bundleId, in: "\(library)/HTTPStorages", kind: .httpStorages)
        }
        addByIdentifierThenName(in: "\(library)/Logs", kind: .logs)
        // Agents are unloaded and removed, so only those named after the app's bundle identifier qualify.
        addEntries(in: "\(library)/LaunchAgents", kind: .launchAgents) {
            $0.hasSuffix(".plist") && Self.entryName($0, startsWithIdentifier: bundleId)
        }
        return found
    }

    public func isSafeLeftoverPath(_ path: String) -> Bool {
        isSafeLeftoverPath(path, home: homeDirectory)
    }

    private func isSafeLeftoverPath(_ path: String, home rawHome: String) -> Bool {
        let canonical = (path as NSString).standardizingPath
        let home = (rawHome as NSString).standardizingPath
        // Leftovers must reside inside user's ~/Library
        guard canonical.hasPrefix("\(home)/Library/") else {
            return false
        }
        if isAppleOwnedLeftover(canonical, home: home) {
            return false
        }
        // Protect critical user root directories
        let prohibitedRoots = [
            "\(home)/Library",
            "\(home)/Library/Preferences",
            "\(home)/Library/Application Support",
            "\(home)/Library/Caches",
            "\(home)/Library/Containers",
            "\(home)/Library/Group Containers",
            "\(home)/Library/Saved Application State"
        ]
        if prohibitedRoots.contains(canonical) {
            return false
        }

        // Apple Neural Engine (ANE) compiled model cache protection
        if canonical.contains("com.apple.e5rt.e5bundlecache") {
            return false
        }

        // Steam & Epic Games installed game libraries protection
        if canonical.contains("/Steam/steamapps") || canonical.contains("/Epic Games") {
            return false
        }

        // The user's whitelist, and a folder with a game library or a whitelisted path inside it
        // (`Application Support/Steam`, matched by name, holds `steamapps`).
        if whitelist.protectsRemoval(of: canonical) {
            return false
        }

        return true
    }

    /// Names of Apple's own data folders that no third-party app's leftovers can legitimately be.
    private static let appleOwnedLeftoverNames: Set<String> = [
        "addressbook", "mail", "messages", "safari", "keychains", "calendars", "cloudstorage", "icloud", "mobile documents"
    ]

    /// True when `~/Library/<category>[/<name>[/…]]` is, or sits inside, something macOS itself owns:
    /// a folder like `Keychains` or `Mail` at either level, or any `com.apple.*` entry.
    private func isAppleOwnedLeftover(_ canonicalPath: String, home: String) -> Bool {
        let relative = canonicalPath.dropFirst(home.count + "/Library/".count)
        let parts = relative.split(separator: "/").map { $0.lowercased() }
        guard let category = parts.first else { return false }
        if Self.appleOwnedLeftoverNames.contains(category) { return true }
        guard parts.count >= 2 else { return false }
        let name = parts[1]
        return name.hasPrefix("com.apple.") || name.hasPrefix("group.com.apple.") || Self.appleOwnedLeftoverNames.contains(name)
    }

    // MARK: - Matching names

    /// A name that can be looked up as one entry of a folder: no path separators, not hidden, not `.`/`..`.
    static func isUsableEntryName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains(":") && !name.contains("\0")
    }

    /// `com.acme.app.plist` and `com.acme.app.helper.plist` start with `com.acme.app`; `com.acme.apple.plist` does not.
    static func entryName(_ entry: String, startsWithIdentifier identifier: String) -> Bool {
        guard !identifier.isEmpty else { return false }
        let entry = entry.lowercased(), identifier = identifier.lowercased()
        return entry == identifier || entry.hasPrefix(identifier + ".")
    }
}
