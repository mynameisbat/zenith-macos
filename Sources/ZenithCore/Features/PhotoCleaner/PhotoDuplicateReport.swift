import CryptoKit
import Foundation

/// Length prefixes keep tuples unambiguous even for arbitrary provider identifiers.
func photoKey(_ fields: [String]) -> Data {
    var hash = SHA256()
    for field in fields {
        let bytes = Data(field.utf8)
        withUnsafeBytes(of: UInt64(bytes.count).bigEndian) { hash.update(bufferPointer: $0) }
        hash.update(data: bytes)
    }
    return Data(hash.finalize())
}

extension PhotoSourceID {
    var fields: [String] {
        switch self {
        case let .folder(volume, root): ["folder", volume, root]
        case let .library(name): ["library", name]
        }
    }

    // The system Photos library is one revocable source. Asset keys still include
    // the PhotoKit session so a local identifier can never match a prior session.
    static let systemStorageKey = photoKey(["system-library"])
    var storageKey: Data { isFolder ? photoKey(fields) : Self.systemStorageKey }

    var isFolder: Bool {
        if case .folder = self { return true }
        return false
    }
}

extension PhotoAsset.ID {
    var fields: [String] {
        switch self {
        case let .file(volume, resource): ["file", volume, resource]
        case let .library(name, local): ["library", name, local]
        }
    }
}

extension PhotoAsset {
    package var canWitness: Bool {
        revision != nil && (byteCount ?? 0) > 0 && protections.isDisjoint(with: [.unverified, .shared, .referenced])
    }

    static func keeperFirst(_ a: Self, _ b: Self) -> Bool {
        if a.canWitness != b.canWitness { return a.canWitness }
        // A drive can be lost or unplugged: never offer the Mac's last copy for removal because one is out there.
        if a.details.isExternal != b.details.isExternal { return b.details.isExternal }
        if a.protections.isEmpty != b.protections.isEmpty { return !a.protections.isEmpty }
        if a.createdAt != b.createdAt {
            return (a.createdAt ?? .distantFuture) < (b.createdAt ?? .distantFuture)
        }
        return a.id.fields.lexicographicallyPrecedes(b.id.fields)
    }
}

extension PhotoGroup: Identifiable {
    var redundantBytes: Int64 {
        guard kind == .exact, members.contains(where: { $0.id == keeper && $0.canWitness }) else { return 0 }
        var total: Int64 = 0
        for item in members where item.id != keeper && item.protections.isEmpty {
            guard let bytes = item.byteCount, bytes <= Int64.max - total else { return 0 }
            total += bytes
        }
        return total
    }
}

/// Matches have no keeper or removal capability. Each set denotes a single byte class.
package struct PhotoSourceComparison: Sendable {
    package var libraryComplete = true
    package var filesComplete = true

    package func missing(fromFiles: Bool) -> Set<PhotoAsset.ID> {
        guard fromFiles ? libraryComplete : filesComplete else { return [] }
        return notFound.filter { ($0.scope == .files) == fromFiles }
    }

    mutating func markIncomplete(files: Bool) {
        if files { filesComplete = false } else { libraryComplete = false }
        let uncertain = notFound.filter { ($0.scope == .files) != files }
        unverified.formUnion(uncertain)
        notFound.subtract(uncertain)
    }

    package var counts: [PhotoSourceID: Int] = [:]
    package var matches: [Set<PhotoAsset.ID>] = []
    package var notFound: Set<PhotoAsset.ID> = []
    package var unverified: Set<PhotoAsset.ID> = []
}

struct PhotoDuplicateReport: Sendable {
    struct Metrics: Sendable {
        var hashed = 0
        var cacheHits = 0
        var comparisons = 0
    }

    var groups: [PhotoGroup] = []
    var analyses: [PhotoAsset.ID: PhotoAnalysis] = [:]
    var metrics = Metrics()
    var comparison: PhotoSourceComparison?
    var cacheFailed = false

    mutating func summarize(_ classes: [[PhotoAsset]], assets: [PhotoAsset], unverified: Set<PhotoAsset.ID>,
                            sources: Set<PhotoSourceID>, incomplete: Set<PhotoSourceID>) {
        var cross = PhotoSourceComparison()
        var matched = Set<PhotoAsset.ID>()
        var ordered: [(group: PhotoGroup, bytes: Int64, id: Data)] = []
        for items in classes {
            let scopes = Dictionary(grouping: items, by: { $0.id.scope })
            if scopes[.files] != nil && scopes.count > 1 {
                let ids = Set(items.map(\.id))
                cross.matches.append(ids)
                matched.formUnion(ids)
            }
            for members in scopes.values where members.count > 1 {
                let sorted = members.sorted(by: PhotoAsset.keeperFirst)
                if let group = PhotoGroup(members: sorted, keeper: sorted[0].id, kind: .exact) {
                    ordered.append((group, group.redundantBytes, group.id))
                }
            }
        }
        groups = ordered.sorted {
            $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id.lexicographicallyPrecedes($1.id)
        }.map(\.group)

        guard Set(sources.map(\.isFolder)).count == 2 else { return }
        var uncertain = Set(incomplete.map(\.isFolder))
        for id in unverified { uncertain.insert(id.scope == .files) }
        for asset in assets {
            for source in asset.sources { cross.counts[source, default: 0] += 1 }
            guard !matched.contains(asset.id) else { continue }
            if unverified.contains(asset.id) || uncertain.contains(asset.id.scope != .files) {
                cross.unverified.insert(asset.id)
            } else {
                cross.notFound.insert(asset.id)
            }
        }
        for files in uncertain { cross.markIncomplete(files: files) }
        comparison = cross
    }
}
