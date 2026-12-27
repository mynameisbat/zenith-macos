import Foundation

package enum PhotoSourceID: Hashable, Sendable {
    case folder(volume: String, root: String)
    case library(String)
}

package enum PhotoRemovalScope: Hashable, Sendable {
    case files
    case library(String)
}

package enum PhotoProtection: Hashable, Sendable {
    case favorite, raw, livePhoto, edited, hidden, shared, referenced, burst, sidecar, unverified
}

/// An ID names a physical resource, independent of its display name and the roots used to find it.
package struct PhotoAsset: Identifiable, Equatable, Sendable {
    package enum ID: Hashable, Sendable {
        case file(volume: String, resource: String)
        case library(library: String, local: String)

        package var scope: PhotoRemovalScope {
            switch self {
            case .file: .files
            case .library(let library, _): .library(library)
            }
        }

        func belongs(to source: PhotoSourceID) -> Bool {
            switch (self, source) {
            case let (.file(volume, resource), .folder(expected, root)):
                !volume.isEmpty && volume == expected && !resource.isEmpty && !root.isEmpty
            case let (.library(library, local), .library(expected)):
                !library.isEmpty && library == expected && !local.isEmpty
            default: false
            }
        }
    }

    enum Media: Sendable { case photo, video }
    package let id: ID
    let sources: Set<PhotoSourceID>
    let revision: String?
    package let name: String?
    let media: Media
    package let createdAt: Date?
    package let byteCount: Int64?
    package let protections: Set<PhotoProtection>

    package struct Details: Equatable, Sendable {
        package var width: Int?
        package var height: Int?
        package var path: String?
        package var format: String?
        var burstID: String?
        var captureDate: Date?
        var isScreenshot = false
        /// On a drive, card or server that can go away, not on a disk that stays with this Mac.
        var isExternal = false
    }
    package let details: Details

    // A folder's file creation date may only identify a bulk copy, not the shutter time.
    var captureTime: Date? { id.scope == .files ? details.captureDate : createdAt }

    package var photoDate: Date? { captureTime ?? createdAt }

    init?(id: ID, sources: Set<PhotoSourceID>, revision: String?, name: String?,
          media: Media = .photo, createdAt: Date? = nil,
          byteCount: Int64? = nil, protections: Set<PhotoProtection> = [], details: Details = .init()) {
        guard !sources.isEmpty, sources.allSatisfy(id.belongs), (byteCount ?? 0) >= 0 else { return nil }
        self.id = id
        self.sources = sources
        self.revision = revision?.isEmpty == false ? revision : nil
        self.name = name
        self.details = details
        self.media = media
        self.createdAt = createdAt
        self.byteCount = byteCount
        self.protections = self.revision == nil || byteCount == 0 ? protections.union([.unverified]) : protections
    }

    func mergingSources(of other: Self) -> Self? {
        guard id == other.id, revision != nil, revision == other.revision, byteCount == other.byteCount,
              media == other.media, createdAt == other.createdAt, name == other.name else { return nil }
        return Self(id: id, sources: sources.union(other.sources), revision: revision, name: name,
                    media: media, createdAt: createdAt, byteCount: byteCount,
                    protections: protections.union(other.protections), details: details)
    }
}

enum PhotoAnalysis: Equatable, Sendable {
    case pending, unverified, failed(PhotoReadError)
    case verified(digest: Data, byteCount: Int64)
}

package struct PhotoGroup: Sendable {
    enum Kind: Sendable { case exact, similar }
    package let id: Data
    package let members: [PhotoAsset]
    package let keeper: PhotoAsset.ID
    let kind: Kind

    init?(members: [PhotoAsset], keeper: PhotoAsset.ID, kind: Kind) {
        let ids = Set(members.map(\.id))
        guard ids.count >= 2, ids.count == members.count, ids.contains(keeper),
              ids.allSatisfy({ $0.scope == keeper.scope }) else { return nil }
        let sorted = members.sorted { $0.id.fields.lexicographicallyPrecedes($1.id.fields) }
        id = photoKey([kind == .exact ? "exact" : "similar"] + sorted.flatMap { $0.id.fields + [$0.revision ?? ""] })
        self.members = members
        self.keeper = keeper
        self.kind = kind
    }
}

package struct PhotoScanProgress: Sendable {
    package enum Phase: Sendable { case listing, analyzing, completed, cancelled, failed }
    let scanID: UUID
    package var source: PhotoSourceID? = nil
    package let phase: Phase
    package let processed: Int
    package let total: Int?
    package let skipped: Int
    package let errors: Int
}

/// Immutable snapshot for review. A plan alone never authorizes a write.
struct PhotoCleanupPlan: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let target: PhotoAsset
        let keeper: PhotoAsset
        let digest: Data
        var similarKeeperDigest: Data? = nil

        var validRelationship: Bool {
            if let other = similarKeeperDigest {
                return other.count == 32 && other != digest && !target.sources.isDisjoint(with: keeper.sources)
            }
            return target.byteCount == keeper.byteCount
        }
    }

    let id = UUID()
    let scanID: UUID
    let scope: PhotoRemovalScope
    let entries: [Entry]
    let byteCount: Int64

    init?(scanID: UUID, entries: [Entry]) {
        guard let scope = entries.first?.target.id.scope else { return nil }
        let targets = Set(entries.map(\.target.id))
        guard targets.count == entries.count else { return nil }
        var evidence: [PhotoAsset.ID: Entry] = [:]
        var total: Int64 = 0
        for entry in entries {
            let target = entry.target, keeper = entry.keeper
            guard target.id.scope == scope, keeper.id.scope == scope, !targets.contains(keeper.id),
                  target.media == .photo, keeper.media == .photo, target.protections.isEmpty,
                  keeper.protections.isDisjoint(with: [.unverified, .shared, .referenced]),
                  let size = target.byteCount, size > 0, keeper.canWitness, entry.validRelationship,
                  entry.digest.count == 32 else { return nil }
            if let previous = evidence[keeper.id] {
                guard previous.keeper == keeper, previous.similarKeeperDigest == entry.similarKeeperDigest,
                      entry.similarKeeperDigest != nil || previous.digest == entry.digest else { return nil }
            }
            evidence[keeper.id] = entry
            let (sum, overflow) = total.addingReportingOverflow(size)
            guard !overflow else { return nil }
            total = sum
        }
        self.scanID = scanID
        self.entries = entries
        self.scope = scope
        byteCount = total
    }
}

package struct PhotoCleanupResult: Sendable {
    package enum Outcome: Sendable { case processed, skipped, cancelled, failed, unknown }
    package let targets: [PhotoAsset]
    package let outcomes: [PhotoAsset.ID: Outcome]
    package let processedBytes: Int64
    package let scope: PhotoRemovalScope

    package func count(_ outcome: Outcome) -> Int {
        outcomes.values.count(where: { $0 == outcome })
    }

    init?(plan: PhotoCleanupPlan, outcomes: [PhotoAsset.ID: Outcome]) {
        guard outcomes.count == plan.entries.count else { return nil }
        var total: Int64 = 0
        for entry in plan.entries {
            guard let outcome = outcomes[entry.target.id], let size = entry.target.byteCount else { return nil }
            if outcome == .processed { total += size } // Bounded by the validated plan total.
        }
        targets = plan.entries.map(\.target)
        scope = plan.scope
        self.outcomes = outcomes
        processedBytes = total
    }
}
