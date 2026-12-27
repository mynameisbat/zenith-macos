import Foundation

/// Session-only choices. Never creates a cleanup plan or authorizes a write.
package struct PhotoSelectionPolicy {
    package private(set) var selected = Set<PhotoAsset.ID>()
    private var membership: [PhotoAsset.ID: Int] = [:]
    private var witnesses = Set<PhotoAsset.ID>()
    private var ordinary: [PhotoAsset.ID: Int64] = [:]
    private var keepers: [Int: PhotoAsset.ID] = [:]
    package private(set) var ambiguous = Set<PhotoAsset.ID>()
    private var manualOnly = false
    private var blocked = Set<Int>()
    package private(set) var redundantBytes: Int64 = 0
    package private(set) var eligibleCount = 0

    init(_ result: PhotoScanResult) {
        guard result.phase == .completed else { return }
        let groups = result.duplicates.groups
        let occurrences = Dictionary(grouping: groups.flatMap(\.members), by: \.id)
        let listed = Dictionary(grouping: result.assets, by: \.id)
        // A Photos reference can point at the very file under review. A byte match is not proof of independence.
        for match in result.duplicates.comparison?.matches ?? [] {
            if match.contains(where: { $0.scope != .files && listed[$0]?.first?.canWitness != true }) {
                ambiguous.formUnion(match)
            }
        }
        for (position, group) in groups.enumerated() where group.kind == .exact {
            guard let keeper = group.members.first(where: { $0.id == group.keeper }), keeper.canWitness,
                  case let .verified(digest, size) = result.duplicates.analyses[group.keeper],
                  digest.count == 32, size > 0, group.members.allSatisfy({ item in
                      !ambiguous.contains(item.id) && occurrences[item.id]?.count == 1 && listed[item.id] == [item] &&
                      item.media == .photo && item.byteCount == size && !result.unverified.contains(item.id) &&
                      result.duplicates.analyses[item.id] == .verified(digest: digest, byteCount: size)
                  }) else { continue }
            keepers[position] = group.keeper
            for item in group.members {
                membership[item.id] = position
                if item.canWitness { witnesses.insert(item.id) }
                if item.protections.isEmpty { ordinary[item.id] = size }
            }
        }
        recount()
    }

    init(similar groups: [PhotoGroup], evidence: [PhotoAsset.ID: Data], ambiguous: Set<PhotoAsset.ID>) {
        self.ambiguous = ambiguous
        manualOnly = true
        let occurrences = Dictionary(grouping: groups.flatMap(\.members), by: \.id)
        for (index, group) in groups.enumerated() where group.kind == .similar {
            guard let keeper = group.members.first(where: { $0.id == group.keeper }), keeper.canWitness,
                  group.members.allSatisfy({ item in
                      item.media == .photo && !ambiguous.contains(item.id) && occurrences[item.id]?.count == 1 &&
                      evidence[item.id]?.count == 32 && !item.sources.isDisjoint(with: keeper.sources)
                  }) else { continue }
            keepers[index] = keeper.id
            for item in group.members where item.canWitness {
                membership[item.id] = index
                witnesses.insert(item.id)
                if item.protections.isEmpty { ordinary[item.id] = item.byteCount }
            }
        }
        recount()
    }

    package func keeper(for id: PhotoAsset.ID) -> PhotoAsset.ID? {
        membership[id].flatMap { keepers[$0] }
    }

    package func mayKeep(_ id: PhotoAsset.ID) -> Bool {
        guard let group = membership[id] else { return false }
        return !blocked.contains(group) && witnesses.contains(id)
    }

    package func maySelect(_ id: PhotoAsset.ID) -> Bool {
        ordinary[id] != nil && mayKeep(id) && keeper(for: id) != id
    }

    mutating func keep(_ id: PhotoAsset.ID) {
        guard mayKeep(id), let group = membership[id] else { return }
        selected.remove(id)
        keepers[group] = id
        recount()
    }

    mutating func toggle(_ id: PhotoAsset.ID) {
        guard maySelect(id) else { return }
        if !selected.insert(id).inserted { selected.remove(id) }
    }

    mutating func smartSelect(visible: Set<PhotoAsset.ID>) {
        guard !manualOnly else { return }
        selected.formUnion(visible.filter(maySelect))
    }

    mutating func clear() { selected.removeAll() }

    mutating func invalidate(_ ids: Set<PhotoAsset.ID>) {
        blocked.formUnion(ids.compactMap { membership[$0] })
        selected = selected.filter(maySelect)
        recount()
    }

    private mutating func recount() {
        eligibleCount = 0
        redundantBytes = 0
        for (id, bytes) in ordinary where maySelect(id) {
            eligibleCount += 1
            redundantBytes = photoTotal(redundantBytes, bytes)
        }
    }
}

func photoTotal(_ total: Int64, _ bytes: Int64) -> Int64 {
    bytes <= Int64.max - total ? total + bytes : .max
}
