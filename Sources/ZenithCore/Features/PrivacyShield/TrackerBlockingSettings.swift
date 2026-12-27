import Foundation
import Observation
import ZenithFoundation

/// Why a list could not be imported.
public enum TrackerListImportError: ZenithError, Equatable {
    case unreadable
    case tooLarge
    case noDomains

    package var category: ZenithLog.Category { .privacyShield }

    package var code: String {
        switch self {
        case .unreadable: return "tracker_list.unreadable"
        case .tooLarge: return "tracker_list.too_large"
        case .noDomains: return "tracker_list.no_domains"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .unreadable: return String(localized: "Zenith could not read that file.")
        case .tooLarge: return String(localized: "That file is too large for a domain list (over 50 MB).")
        case .noDomains: return String(localized: "No domain names were found in that file. Zenith reads hosts files, plain lists with one domain per line, and ad-blocker rules such as ||ads.example.com^.")
        }
    }
}

/// What happened to a domain the user typed.
public enum TrackerDomainEntryResult: Equatable, Sendable {
    case added(String)
    case alreadyListed(String)
    case invalid
}

/// Whether Privacy Shield blocks trackers, and the lists it uses: one the user imported, domains
/// they added, and domains they never want blocked. Saved in `UserDefaults` (the lists of names) and in a text file
/// (an imported list, which can have hundreds of thousands of entries).
///
/// Off until the user turns it on: blocking changes what loads on web pages, so it is their choice.
@MainActor
@Observable
public final class TrackerBlockingSettings {
    public static let shared = TrackerBlockingSettings()

    public enum Keys {
        public static let isEnabled = "zenith_tracker_blocking_enabled"
        public static let customDomains = "zenith_tracker_blocking_custom"
        public static let allowedDomains = "zenith_tracker_blocking_allowed"
        public static let importedListName = "zenith_tracker_blocking_imported_name"
        public static let importedDomainCount = "zenith_tracker_blocking_imported_count"
    }

    /// The largest list file that is read, in bytes.
    public static let maxListFileBytes = 50 * 1024 * 1024
    static let importedFileName = "tracker-blocklist-imported.txt"

    public var isEnabled: Bool {
        didSet {
            userDefaults.set(isEnabled, forKey: Keys.isEnabled)
            applyToBlocklist()
        }
    }

    /// Domains the user added to block, in the order they added them.
    public private(set) var customDomains: [String]
    /// Domains the user never wants blocked.
    public private(set) var allowedDomains: [String]
    /// The file name of the imported list, if there is one.
    public private(set) var importedListName: String?
    public private(set) var importedDomainCount: Int

    /// What the proxy checks. Kept up to date by this object; empty while blocking is off.
    public let blocklist: TrackerBlocklist

    private let userDefaults: UserDefaults
    private let storageDirectory: URL

    public init(
        userDefaults: UserDefaults = .standard,
        storageDirectory: URL? = nil,
        blocklist: TrackerBlocklist = TrackerBlocklist()
    ) {
        self.userDefaults = userDefaults
        self.storageDirectory = storageDirectory ?? Self.defaultStorageDirectory
        self.blocklist = blocklist
        self.isEnabled = userDefaults.object(forKey: Keys.isEnabled) as? Bool ?? false
        self.customDomains = Self.cleaned(userDefaults.stringArray(forKey: Keys.customDomains) ?? [])
        self.allowedDomains = Self.cleaned(userDefaults.stringArray(forKey: Keys.allowedDomains) ?? [])

        self.importedListName = userDefaults.string(forKey: Keys.importedListName)
        self.importedDomainCount = userDefaults.integer(forKey: Keys.importedDomainCount)
        if !isEnabled, importedListName != nil, importedDomainCount == 0 || !importedFileExists {
            // Imported before the count was stored, or the file is gone: one look at the file settles both.
            _ = loadImportedDomains()
        }
        applyToBlocklist()
    }

    static var defaultStorageDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Zenith", isDirectory: true)
    }

    /// How many domains are blocked right now: zero while blocking is off.
    public var activeDomainCount: Int {
        access(keyPath: \.activeDomainCount)
        return blocklist.blockedCount
    }


    // MARK: - Domains the user typed

    @discardableResult
    public func addCustomDomain(_ text: String) -> TrackerDomainEntryResult {
        guard let domain = TrackerBlocklist.normalize(text) else { return .invalid }
        guard !customDomains.contains(domain) else { return .alreadyListed(domain) }
        customDomains.append(domain)
        userDefaults.set(customDomains, forKey: Keys.customDomains)
        if isEnabled {   // one more entry: no need to rebuild the set
            withMutation(keyPath: \.activeDomainCount) { blocklist.insertBlocked(normalized: domain) }
        }
        return .added(domain)
    }

    public func removeCustomDomain(_ domain: String) {
        guard let index = customDomains.firstIndex(of: domain) else { return }
        customDomains.remove(at: index)
        userDefaults.set(customDomains, forKey: Keys.customDomains)
        applyToBlocklist()
    }

    @discardableResult
    public func addAllowedDomain(_ text: String) -> TrackerDomainEntryResult {
        guard let domain = TrackerBlocklist.normalize(text) else { return .invalid }
        guard !allowedDomains.contains(domain) else { return .alreadyListed(domain) }
        allowedDomains.append(domain)
        userDefaults.set(allowedDomains, forKey: Keys.allowedDomains)
        blocklist.replaceAllowed(normalized: Set(allowedDomains))   // also counts while blocking is off (filtering resolvers)
        return .added(domain)
    }

    public func removeAllowedDomain(_ domain: String) {
        guard let index = allowedDomains.firstIndex(of: domain) else { return }
        allowedDomains.remove(at: index)
        userDefaults.set(allowedDomains, forKey: Keys.allowedDomains)
        blocklist.replaceAllowed(normalized: Set(allowedDomains))   // also counts while blocking is off (filtering resolvers)
    }

    // MARK: - Imported list

    /// Reads a hosts file or domain list and uses it from now on, in place of any list imported before.
    /// - Returns: How many domains it holds.
    @discardableResult
    public func importList(from url: URL) throws -> Int {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= Self.maxListFileBytes else { throw TrackerListImportError.tooLarge }
        guard let data = try? Data(contentsOf: url) else { throw TrackerListImportError.unreadable }
        guard data.count <= Self.maxListFileBytes else { throw TrackerListImportError.tooLarge }

        let domains = TrackerBlocklist.parseList(String(decoding: data, as: UTF8.self))
        guard !domains.isEmpty else { throw TrackerListImportError.noDomains }

        do {
            try FileManager.default.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
            try domains.joined(separator: "\n").write(
                to: importedFile,
                atomically: true,
                encoding: .utf8
            )
        } catch {
            throw TrackerListImportError.unreadable
        }

        importedDomainCount = domains.count
        importedListName = url.lastPathComponent
        userDefaults.set(url.lastPathComponent, forKey: Keys.importedListName)
        userDefaults.set(domains.count, forKey: Keys.importedDomainCount)
        applyToBlocklist(imported: Set(domains))
        return domains.count
    }

    public func removeImportedList() {
        try? FileManager.default.removeItem(at: importedFile)
        userDefaults.removeObject(forKey: Keys.importedListName)
        userDefaults.removeObject(forKey: Keys.importedDomainCount)
        importedDomainCount = 0
        importedListName = nil
        applyToBlocklist()
    }

    // MARK: - Internals

    /// - Parameter imported: the imported list when the caller has just read it; otherwise its file is read, if needed.
    private func applyToBlocklist(imported: Set<String>? = nil) {
        withMutation(keyPath: \.activeDomainCount) { replaceBlocklist(imported: imported) }
    }

    private func replaceBlocklist(imported: Set<String>?) {
        if isEnabled {
            // Every part is already normalized: the imported list when it was
            // read, and the user's entries when they were added. Nothing here is cleaned again.
            blocklist.replace(
                normalizedBlocked: (imported ?? loadImportedDomains()).union(customDomains),
                normalizedAllowed: Set(allowedDomains)
            )
        } else {
            // Nothing is blocked, but the never-block list still counts: it also keeps a filtering resolver
            // (AdGuard DNS, NextDNS) from blocking those names.
            blocklist.replace(normalizedBlocked: [], normalizedAllowed: Set(allowedDomains))
        }
    }


    private static func cleaned(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.compactMap(TrackerBlocklist.normalize).filter { seen.insert($0).inserted }
    }

    private var importedFile: URL { storageDirectory.appendingPathComponent(Self.importedFileName) }
    private var importedFileExists: Bool { FileManager.default.fileExists(atPath: importedFile.path) }

    /// Reads the imported list from its file. Nothing keeps it apart from `blocklist`, and that is empty while blocking
    /// is off: a long list is tens of megabytes.
    private func loadImportedDomains() -> Set<String> {
        guard importedListName != nil else { return [] }
        var domains = Set<String>()
        if let data = try? Data(contentsOf: importedFile), data.count <= Self.maxListFileBytes {
            domains = Set(TrackerBlocklist.parseList(String(decoding: data, as: UTF8.self)))
        }
        if domains.isEmpty {
            // A list was imported but its file is gone or holds nothing: log why none of it is blocked.
            ErrorReporter.shared.report(
                TrackerListImportError.unreadable, operation: "Loading the imported tracker list",
                category: .privacyShield, presentation: .logOnly
            )
            importedListName = nil
        }
        if importedDomainCount != domains.count {
            importedDomainCount = domains.count
            userDefaults.set(domains.count, forKey: Keys.importedDomainCount)
        }
        return domains
    }
}
