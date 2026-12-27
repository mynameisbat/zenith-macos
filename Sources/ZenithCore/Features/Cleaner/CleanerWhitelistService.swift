import Foundation
import Synchronization

/// Service managing custom user-defined and statutory whitelists,
/// protecting critical directories and applications from deletion across all cleaner modules.
/// Modeled after Mole's `mo whitelist`.
///
/// The user's own list is a file written by hand: `{"paths": ["/Volumes/Work/keep"], "bundleIds": ["com.spotify.client"]}`.
/// An app on it is neither uninstalled nor slimmed, and what it keeps stays too. When the file is there but cannot be
/// read, nobody knows what it protects, so everything counts as protected until it can be read again (`problem`).
///
/// The Clean Photos scripts (`check_clean_photos.sh` and others) compile this file with the photo code alone, so it uses
/// no other service.
public final class CleanerWhitelistService: Sendable {
    public static let shared = CleanerWhitelistService()

    /// Why no cleaning tool may remove anything: the list is there and cannot be read.
    public struct Problem: Equatable, Sendable {
        public let file: URL
        /// The line the mistake is on, when the parser knows it.
        public let line: Int?

        /// What to tell the user.
        public var message: String {
            String(localized: "Zenith cannot read your list of protected items, so its cleaning tools remove nothing. Correct the file, or move it away to go on without the list.")
        }

        /// The file and the line, the way editors write it: `~/.config/zenith/whitelist.json:4`.
        public var location: String {
            let path = (file.path as NSString).abbreviatingWithTildeInPath
            return line.map { "\(path):\($0)" } ?? path
        }
    }

    /// What the file was like when it was read. The status change time also moves when only its permissions change.
    private enum Stamp: Equatable, Sendable {
        case missing
        /// A link that leads nowhere, or a folder Zenith may not look into.
        case unreachable
        case file(inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int)

        init(_ url: URL) {
            var info = stat()
            if stat(url.path, &info) == 0 {
                self = .file(inode: info.st_ino, size: info.st_size,
                             seconds: info.st_ctimespec.tv_sec, nanoseconds: info.st_ctimespec.tv_nsec)
            } else if lstat(url.path, &info) != 0, errno == ENOENT || errno == ENOTDIR {
                self = .missing
            } else {
                self = .unreachable
            }
        }
    }

    /// What the file said when it was last read. A check works on a copy, so its file system calls do not hold the lock.
    private struct List: Sendable {
        var paths: Set<String> = []
        /// In lowercase.
        var bundleIds: Set<String> = []
        var unreadable: Problem?
    }

    private struct State: Sendable {
        var list = List()
        var stamp = Stamp.missing
    }

    private let state = Mutex(State())
    private let storageURL: URL

    public init(storageURL: URL? = nil) {
        if let custom = storageURL {
            self.storageURL = custom
        } else {
            let configDir = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config", isDirectory: true)
                .appendingPathComponent("zenith", isDirectory: true)
            try? FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
            self.storageURL = configDir.appendingPathComponent("whitelist.json")
        }
        state.withLock { load(&$0) }
    }

    /// Set while the user's list cannot be read, and with it nothing may be removed.
    public var problem: Problem? {
        refresh()
        return state.withLock { $0.list.unreadable }
    }

    /// Checks if a path or any of its parent directories is whitelisted, or belongs to a whitelisted app.
    public func isWhitelisted(path: String) -> Bool {
        refresh()
        return protects(path, orWhatItHolds: false, in: currentList)
    }

    /// Whether removing `path` would remove something protected: the path itself or a folder above it
    /// (`isWhitelisted`), or a whitelisted path, something of a whitelisted app or a game library *inside* it.
    ///
    /// Every deletion gate asks this, not `isWhitelisted`: whitelisting `Caches/Foo/keep` must also stop the
    /// removal of `Caches/Foo`, and a Steam folder holding `steamapps` is a game library however it was found.
    public func protectsRemoval(of path: String) -> Bool {
        refresh()
        if protects(path, orWhatItHolds: true, in: currentList) { return true }
        return Self.holdsGameLibrary((path as NSString).standardizingPath)
    }

    /// Whether the user's list names this app: by its identifier, or by a path that the app is, lies in or holds.
    ///
    /// Not `protectsRemoval(of:)`, which also goes by the names of game folders: "Epic Games Launcher.app" is an app
    /// like any other.
    public func protectsApp(at path: String, identifier: String?) -> Bool {
        refresh()
        let list = currentList
        if list.unreadable != nil { return true }
        if let identifier, list.bundleIds.contains(identifier.lowercased()) { return true }
        return meetsListedPath(path, orInside: true, in: list)
    }

    private var currentList: List { state.withLock { $0.list } }

    /// The part of `isWhitelisted` and `protectsRemoval(of:)` that reads the list.
    private func protects(_ path: String, orWhatItHolds: Bool, in list: List) -> Bool {
        if list.unreadable != nil { return true }
        let normalized = (path as NSString).standardizingPath

        // Statutory Apple Neural Engine & Game Protections
        if normalized.contains("com.apple.e5rt.e5bundlecache") ||
           normalized.contains("Steam/steamapps") ||
           normalized.contains("Epic Games") {
            return true
        }

        return meetsListedPath(path, orInside: orWhatItHolds, in: list)
            || belongsToListedApp(normalized, in: list)
            || orWhatItHolds && holdsFilesOfListedApp(normalized, in: list)
    }

    // MARK: - Listed paths

    /// Whether `path` is a listed path, lies in one or, with `orInside`, holds one. Each side counts as it is spelled
    /// and with its symbolic links followed. None of that is remembered: a link can be changed and a drive mounted at
    /// any moment, and an old "not protected" would let something be deleted.
    private func meetsListedPath(_ path: String, orInside: Bool, in list: List) -> Bool {
        let paths = list.paths
        guard !paths.isEmpty else { return false }
        func meets(_ path: String, _ rule: String) -> Bool {
            Self.lies(path, in: rule) || orInside && Self.lies(rule, in: path)
        }
        let spelled = Self.comparable((path as NSString).standardizingPath)
        let rules = paths.map { Self.comparable(($0 as NSString).standardizingPath) }
        if rules.contains(where: { meets(spelled, $0) }) { return true }

        let real = Self.comparable(Self.followingLinks((path as NSString).expandingTildeInPath))
        if rules.contains(where: { meets(real, $0) }) { return true }
        return paths.contains {
            let rule = Self.comparable(Self.followingLinks(($0 as NSString).expandingTildeInPath))
            return meets(spelled, rule) || meets(real, rule)
        }
    }

    /// A path as `meetsListedPath` compares it: with the `/private` that `standardizingPath` takes off what is behind
    /// `/var`, `/tmp` and `/etc`, and lowercased here, once. `lies` ignores case anyway, but on a string straight from
    /// `NSString` it takes 30 times as long.
    private static func comparable(_ path: String) -> String {
        let path = path.lowercased()
        return path.hasPrefix("/var/") || path.hasPrefix("/tmp/") || path.hasPrefix("/etc/") ? "/private" + path : path
    }

    /// `path` with the symbolic links followed in as much of it as is there. The rest, a drive that is not mounted for
    /// example, stays as it is spelled.
    private static func followingLinks(_ path: String) -> String {
        var info = stat()
        if lstat(path, &info) == 0 {
            if info.st_mode & S_IFMT == S_IFDIR, let folder = pathOnDisk(path) { return folder }
            if info.st_mode & S_IFMT == S_IFLNK, let target = realpath(path, nil) {
                defer { free(target) }
                return followingLinks(String(cString: target))
            }
        }
        // A file keeps its own name: asked for the path of a hard link, the system may give another of its names.
        let folder = (path as NSString).deletingLastPathComponent
        guard !folder.isEmpty, folder != path else { return path }
        return (followingLinks(folder) as NSString).appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// Where a folder really is. One call, a tenth of what `realpath` takes, and Clean Photos asks for every photo.
    private static func pathOnDisk(_ path: String) -> String? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_FULLPATH)
        // The reply: its own length, then where the text starts (counted from that field) and how long it is.
        var reply = [UInt8](repeating: 0, count: Int(PATH_MAX) + 16)
        guard getattrlist(path, &request, &reply, reply.count, 0) == 0 else { return nil }
        return reply.withUnsafeBytes { bytes in
            let start = 4 + Int(bytes.loadUnaligned(fromByteOffset: 4, as: Int32.self))
            let end = start + Int(bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self)) - 1    // without the NUL
            guard start < end, end <= bytes.count else { return nil }
            return String(decoding: bytes[start..<end], as: UTF8.self)
        }
    }

    /// Whether `path` is `folder` or something in it, in capitals or not: the disk does not tell them apart either.
    private static func lies(_ path: String, in folder: String) -> Bool {
        let path = path.lowercased(), folder = folder.lowercased()
        return path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    /// A folder that holds an installed game library (Steam's `steamapps`, an `Epic Games` folder) directly inside it.
    private static func holdsGameLibrary(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        for child in ["steamapps", "Epic Games"] {
            let childPath = (path as NSString).appendingPathComponent(child)
            if FileManager.default.fileExists(atPath: childPath, isDirectory: &isDirectory), isDirectory.boolValue {
                return true
            }
        }
        return false
    }

    // MARK: - What belongs to an app

    /// Whether `path` is, or lies in, something that an app on the list keeps: an entry named after its identifier
    /// (`com.acme.app.savedState`, `TEAM.com.acme.app`), or a folder known to be its own.
    private func belongsToListedApp(_ path: String, in list: List) -> Bool {
        let bundleIds = list.bundleIds
        guard !bundleIds.isEmpty else { return false }
        let path = path.lowercased()
        return bundleIds.contains { identifier in
            if path.contains(identifier), path.split(separator: "/").contains(where: {
                Self.entryName(String($0), containsIdentifier: identifier)
            }) { return true }
            return Self.otherFolders(of: identifier).contains { folder in
                guard let found = path.range(of: folder) else { return false }
                // "Rider2026.3" is Rider's, "Chrome Beta" is not Chrome's.
                return path[found.upperBound...].first.map { $0 == "/" || $0.isNumber } ?? true
            }
        }
    }

    /// Whether something that an app on the list keeps is in `folder`, up to `levels` down, as Chrome's cache is in
    /// `Caches/Google`. Only names are read, and no link below `folder` is followed: removing one leaves its target.
    private func holdsFilesOfListedApp(_ folder: String, in list: List, levels: Int = 2) -> Bool {
        guard !list.bundleIds.isEmpty, let directory = opendir(folder) else { return false }
        defer { closedir(directory) }
        var below: [String] = []
        while let entry = readdir(directory) {
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) { String(decoding: $0.prefix(length), as: UTF8.self) }
            if name == "." || name == ".." { continue }
            let path = "\(folder)/\(name)"
            if belongsToListedApp(path, in: list) { return true }
            guard levels > 1 else { continue }
            var info = stat()    // for a file system that does not say what an entry is
            if entry.pointee.d_type == DT_DIR ||
                entry.pointee.d_type == DT_UNKNOWN && lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR {
                below.append(path)
            }
        }
        return below.contains { holdsFilesOfListedApp($0, in: list, levels: levels - 1) }
    }

    /// Folders that an app does not name after its identifier, as far as the System scan offers them. In lowercase, from
    /// the home folder on; a version may follow.
    private static func otherFolders(of identifier: String) -> [String] {
        // JetBrains' early-access builds keep the folders of the release.
        let identifier = identifier.hasSuffix("-eap") ? String(identifier.dropLast(4)) : identifier
        let simulators = ["/library/developer/coresimulator", "/library/logs/coresimulator"]
        func cachesAndLogs(_ name: String) -> [String] { ["/library/caches/" + name, "/library/logs/" + name] }
        switch identifier {
        case "com.anthropic.claudefordesktop": return ["/library/logs/claude"]
        case "com.apple.dt.xcode": return ["/library/developer/xcode"] + simulators
        case "com.apple.iphonesimulator": return simulators
        case "com.brave.browser": return ["/library/caches/bravesoftware/brave-browser"]
        case "com.google.android.studio": return cachesAndLogs("google/androidstudio")
        case "com.google.chrome": return ["/library/caches/google/chrome"]
        case "com.jetbrains.intellij": return cachesAndLogs("jetbrains/intellijidea")
        case "com.jetbrains.intellij.ce": return cachesAndLogs("jetbrains/ideaic")
        case "com.jetbrains.pycharm.ce": return cachesAndLogs("jetbrains/pycharmce")
        case "com.microsoft.edgemac": return ["/library/caches/microsoft edge"]
        case "com.todesktop.230313mzl4w4u92": return ["/library/application support/cursor"]    // Cursor
        case "company.thebrowser.browser": return ["/library/caches/arc"]
        case "org.mozilla.firefox": return ["/library/caches/firefox", "/library/caches/mozilla"]
        default:
            // The other JetBrains IDEs: `com.jetbrains.rider` keeps `JetBrains/Rider2026.3`.
            let maker = "com.jetbrains."
            return identifier.hasPrefix(maker) ? cachesAndLogs("jetbrains/" + identifier.dropFirst(maker.count)) : []
        }
    }

    /// A bundle identifier worth matching files against: letters, digits, `-`, `_`, and at least two dot-separated
    /// parts. A one-word identifier would claim any folder of that name.
    static func isUsableBundleIdentifier(_ identifier: String) -> Bool {
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return parts.allSatisfy { part in !part.isEmpty && part.unicodeScalars.allSatisfy { allowed.contains($0) } }
    }

    /// `group.com.acme.app` and `TEAMID.com.acme.app.shared` contain `com.acme.app` as whole components.
    static func entryName(_ entry: String, containsIdentifier identifier: String) -> Bool {
        guard !identifier.isEmpty else { return false }
        let entry = entry.lowercased(), identifier = identifier.lowercased()
        return entry == identifier
            || entry.hasPrefix(identifier + ".")
            || entry.hasSuffix("." + identifier)
            || entry.contains("." + identifier + ".")
    }

    // MARK: - Changing the list

    /// Adds a directory or file path to the whitelist.
    public func addPath(_ path: String) {
        let normalized = (path as NSString).standardizingPath
        edit { $0.paths.insert(normalized) }
    }

    /// Removes a path from the whitelist.
    public func removePath(_ path: String) {
        let normalized = (path as NSString).standardizingPath
        edit { $0.paths.remove(normalized) }
    }

    /// Adds a bundle identifier to the whitelist.
    public func addBundleId(_ bundleId: String) {
        let lower = bundleId.lowercased()
        edit { $0.bundleIds.insert(lower) }
    }

    /// Removes a bundle identifier from the whitelist.
    public func removeBundleId(_ bundleId: String) {
        let lower = bundleId.lowercased()
        edit { $0.bundleIds.remove(lower) }
    }

    /// All currently active custom whitelisted paths.
    public var allPaths: [String] {
        refresh()
        return currentList.paths.sorted()
    }

    /// All currently active whitelisted bundle IDs.
    public var allBundleIds: [String] {
        refresh()
        return currentList.bundleIds.sorted()
    }

    /// Clears custom entries and restores default protection rules.
    public func resetToDefaults() {
        edit {
            $0.paths.removeAll()
            $0.bundleIds.removeAll()
        }
    }

    // MARK: - Persistence

    /// Changes the list and saves it. A list that cannot be read is left alone: saving would replace the file the user
    /// can still correct, and forget what it protected.
    private func edit(_ change: (inout List) -> Void) {
        refresh()
        // Saved under the lock, so two changes cannot reach the file in the wrong order.
        state.withLock { state in
            guard state.list.unreadable == nil else { return }
            change(&state.list)
            persist(state.list)
        }
    }

    /// Reads the file again if it has changed: it is edited by hand, also while Zenith runs. A file that could not be
    /// read is always tried again, because the reason may have been a passing one.
    private func refresh() {
        let current = Stamp(storageURL)
        guard state.withLock({ $0.stamp != current || $0.list.unreadable != nil }) else { return }
        state.withLock { load(&$0) }
    }

    /// Runs under the lock.
    private func load(_ state: inout State) {
        state.stamp = Stamp(storageURL)    // before reading, so a change made meanwhile is seen at the next check
        state.list = List()
        guard state.stamp != .missing else { return }

        var data = Data()
        var mistake: Int?    // where in the file, when it is not the parser that finds it
        do {
            data = try Data(contentsOf: storageURL)
            guard let list = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            // A word Zenith does not know ("path") would protect nothing without a sign, so it is a mistake too.
            if let word = list.keys.sorted().first(where: { $0 != "paths" && $0 != "bundleIds" }) {
                mistake = Self.offset(of: word, in: data)
                throw CocoaError(.fileReadCorruptFile)
            }
            guard let savedPaths = (list["paths"] ?? [String]()) as? [String],
                  let savedBundles = (list["bundleIds"] ?? [String]()) as? [String]
            else { throw CocoaError(.fileReadCorruptFile) }
            // So is an entry that fits nothing: a path from no particular folder, an app's name, a pattern.
            if let entry = savedPaths.first(where: Self.fitsNothing)
                ?? savedBundles.first(where: { !Self.isUsableBundleIdentifier($0) }) {
                mistake = Self.offset(of: entry, in: data)
                throw CocoaError(.fileReadCorruptFile)
            }
            state.list.paths = Set(savedPaths)
            state.list.bundleIds = Set(savedBundles.map { $0.lowercased() })
        } catch {
            let offset = mistake ?? (error as NSError).userInfo["NSJSONSerializationErrorIndex"] as? Int
            state.list.unreadable = Problem(file: storageURL, line: offset.map { data.prefix($0).count { $0 == 0x0A } + 1 })
        }
    }

    /// A listed path that nothing can answer to: from no particular folder, a pattern, pasted from Terminal with its
    /// backslashes, or with a space at its end. A real name may hold the last three, so one that is there counts.
    private static func fitsNothing(_ entry: String) -> Bool {
        let path = (entry as NSString).standardizingPath
        guard path.hasPrefix("/") else { return true }
        var info = stat()
        return (path.contains("*") || path.contains("\\") || path.last?.isWhitespace == true) && lstat(path, &info) != 0
    }

    /// Where `word` is written in the file, looked for the way JSON writes it (a backslash is two there).
    private static func offset(of word: String, in data: Data) -> Int? {
        guard let list = try? JSONSerialization.data(withJSONObject: [word], options: .withoutEscapingSlashes) else { return nil }
        return data.range(of: list.dropFirst().dropLast())?.lowerBound
    }

    private func persist(_ list: List) {
        let dict: [String: Any] = [
            "paths": Array(list.paths),
            "bundleIds": Array(list.bundleIds)
        ]
        if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted]) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
