import Foundation

package enum PhotoFrequency: String, Codable, Sendable, CaseIterable {
    case off, daily, weekly
    func next(after date: Date) -> Date? {
        self == .off ? nil : date.addingTimeInterval(self == .daily ? 86_400 : 604_800)
    }
}

/// The Island never receives asset identifiers, filenames, URLs, or the selection.
package struct PhotoActivity: Equatable, Sendable {
    package let processed: Int
    package let total: Int?
    package let analyzing: Bool

    package init(_ progress: PhotoScanProgress?) {
        processed = progress?.processed ?? 0
        total = progress?.total
        analyzing = progress?.phase == .analyzing
    }
}

package enum PhotoShortcutScope {
    package static func accepts(key: Bool, editing: Bool, modal: Bool, busy: Bool) -> Bool {
        key && !editing && !modal && !busy
    }
}

/// The schedule is an explicit snapshot. Adding a folder or using the Shelf never enrolls it.
@MainActor
package struct PhotoAutomation {
    struct Root: Codable, Sendable {
        let key: Data
        let bookmark: Data?
        let library: Bool
    }

    private struct Plan: Codable {
        var frequency = PhotoFrequency.off
        var next: Date?
        var roots: [Root] = []
        var counts: [String: Int] = [:]

        // Persisted preferences can be stale or damaged. Reject the entire snapshot
        // before resolving a bookmark or constructing the system library client.
        var canRestore: Bool {
            guard frequency != .off, let next, next.timeIntervalSinceReferenceDate.isFinite,
                  !roots.isEmpty, Set(roots.map(\.key)).count == roots.count,
                  counts.values.allSatisfy({ $0 >= 0 }) else { return false }
            return roots.allSatisfy { root in
                if root.library { return root.key == PhotoSourceID.systemStorageKey && root.bookmark == nil }
                return root.key.count == 32 && root.key != PhotoSourceID.systemStorageKey &&
                    root.bookmark?.isEmpty == false
            }
        }
    }

    private static let preference = "zenith.cleanPhotos.schedule.v1"
    package static var hasSavedPlan: Bool { UserDefaults.standard.data(forKey: preference) != nil }
    private let defaults: UserDefaults?
    private var plan = Plan()
    package var frequency: PhotoFrequency { plan.frequency }
    package var next: Date? { plan.next }
    var roots: [Root] { plan.roots }
    var persistent: Bool { defaults != nil }

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.preference),
           let stored = try? PropertyListDecoder().decode(Plan.self, from: data),
           stored.canRestore {
            plan = stored
        }
    }

    package func includes(_ id: PhotoSourceID) -> Bool {
        plan.roots.contains { $0.key == id.storageKey }
    }

    nonisolated static func capture(_ sources: [PhotoCleanerModel.Source], persist: Bool) throws -> [Root] {
        try sources.map { source in
            var data: Data?
            if source.id.isFolder && persist {
                guard let folder = source.folder else { throw PhotoReadError.unavailable }
                data = try folder.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil,
                                               relativeTo: nil)
            }
            return Root(key: source.id.storageKey, bookmark: data, library: !source.id.isFolder)
        }
    }

    nonisolated static func resolve(_ root: Root, whitelist: CleanerWhitelistService = .shared) throws -> (any PhotoSource, URL?) {
        if root.library { return (PhotosLibrarySource.system(), nil) }
        guard let bookmark = root.bookmark else { throw PhotoReadError.unavailable }
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale else { throw PhotoReadError.unavailable }
        let source = try FolderPhotoSource(root: url, whitelist: whitelist)
        guard source.id.storageKey == root.key else { throw PhotoReadError.unavailable }
        return (source, url)
    }

    mutating func configure(_ frequency: PhotoFrequency, roots: [Root], now: Date) {
        guard frequency != .off, !roots.isEmpty else {
            plan = Plan()
            defaults?.removeObject(forKey: Self.preference)
            return
        }
        plan.roots = roots
        retainActiveScopes()
        plan.frequency = frequency
        plan.next = frequency.next(after: now)
        save()
    }

    mutating func forget(_ id: PhotoSourceID) {
        guard includes(id) else { return }
        plan.roots.removeAll { $0.key == id.storageKey }
        retainActiveScopes()
        if plan.roots.isEmpty { configure(.off, roots: [], now: Date()) }
        else { save() }
    }

    private mutating func retainActiveScopes() {
        let files = plan.roots.contains { !$0.library }
        let photos = plan.roots.contains { $0.library }
        plan.counts = plan.counts.filter { $0.key.hasPrefix("f.") ? files : photos }
    }

    mutating func advance(_ date: Date) {
        plan.next = frequency.next(after: date)
        save()
    }

    /// Only a complete observation can replace the baseline. Count by verified content class,
    /// not by keeper or local ID, which may change between launches.
    mutating func observe(_ groups: [PhotoGroup], analyses: [PhotoAsset.ID: PhotoAnalysis]) -> Int {
        var current: [String: Int] = [:]
        for group in groups where group.kind == .exact {
            guard case let .verified(digest, size) = analyses[group.keeper], size > 0,
                  group.members.allSatisfy({ analyses[$0.id] == .verified(digest: digest, byteCount: size) })
            else { continue }
            let key = photoKey([group.keeper.scope == .files ? "files" : "photos", digest.base64EncodedString()])
            let scope = group.keeper.scope == .files ? "f." : "p."
            current[scope + key.base64EncodedString(), default: 0] += group.members.count - 1
        }
        let increase = current.reduce(0) { $0 + max(0, $1.value - (plan.counts[$1.key] ?? 0)) }
        plan.counts = current
        save()
        return increase
    }

    private func save() {
        guard let defaults, let data = try? PropertyListEncoder().encode(plan) else { return }
        defaults.set(data, forKey: Self.preference)
    }
}
