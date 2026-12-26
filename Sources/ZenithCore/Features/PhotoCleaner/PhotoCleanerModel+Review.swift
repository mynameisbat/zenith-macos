import Foundation

extension PhotoCleanerModel {
    package func keep(_ id: PhotoAsset.ID) {
        guard reviewingGroups, !busy, policy.mayKeep(id) else { return }
        let old = policy.keeper(for: id)
        policy.keep(id)
        if page == .similar, let index = positions[id] { manualKeep[groups[index].id] = id }
        if layer == .compare || (layer == .preview && previewOrigin == .compare) {
            if focus == id && old != id { focus = old }
        } else { focus = id }
        updateReview()
    }

    package func smartSelect() {
        guard page == .duplicates, layer == .grid, phase == .finished else { return }
        policy.smartSelect(visible: Set(positions.keys))
        discarded = 0
        updateReview()
    }

    package func clearSelection() {
        policy.clear()
        updateReview()
    }

    package func toggle(_ id: PhotoAsset.ID) {
        guard reviewingGroups, !busy, policy.maySelect(id) else { return }
        policy.toggle(id)
        focus = id
        discarded = 0
        updateReview()
    }

    func updateReview() {
        pending = nil
        if case .confirmation = layer { layer = .review }
        let byScope = Dictionary(grouping: policy.selected.compactMap { assets[$0] }, by: { $0.id.scope })
        sections = byScope.map { scope, items in
            Section(scope: scope, targets: items.sorted { $0.id.fields.lexicographicallyPrecedes($1.id.fields) })
        }.sorted { $0.targets[0].id.fields.lexicographicallyPrecedes($1.targets[0].id.fields) }
        if layer == .review && sections.isEmpty { layer = .grid }
    }

    package func review() {
        guard !busy, !sections.isEmpty, layer == .grid else { return }
        layer = .review
    }

    package func confirm(_ scope: PhotoRemovalScope) {
        guard layer == .review, let plan = makePlan(scope) else { return }
        pending = plan
        layer = .confirmation(scope)
    }

    private func makePlan(_ scope: PhotoRemovalScope) -> PhotoCleanupPlan? {
        guard phase == .finished, reviewingGroups,
              let section = sections.first(where: { $0.scope == scope }) else { return nil }
        var entries: [PhotoCleanupPlan.Entry] = []
        for item in section.targets {
            guard policy.selected.contains(item.id), policy.maySelect(item.id),
                  let id = policy.keeper(for: item.id), let keeper = assets[id], policy.mayKeep(id),
                  !policy.selected.contains(id), let group = positions[id], positions[item.id] == group else { return nil }
            if page == .similar {
                guard groups[group].kind == .similar, match(groups[group]) != nil,
                      let targetHash = visual?.evidence[item.id], let keeperHash = visual?.evidence[id] else { return nil }
                entries.append(.init(target: item, keeper: keeper, digest: targetHash, similarKeeperDigest: keeperHash))
            } else {
                guard groups[group].kind == .exact, case let .verified(digest, _) = analyses[item.id],
                      analyses[id] == analyses[item.id] else { return nil }
                entries.append(.init(target: item, keeper: keeper, digest: digest))
            }
        }
        return PhotoCleanupPlan(scanID: session, entries: entries)
    }

    package func approve(_ id: UUID) async {
        guard !Task.isCancelled, let writes, let plan = pending, plan.id == id, plan.scanID == session,
              layer == .confirmation(plan.scope), makePlan(plan.scope)?.entries == plan.entries else { return }
        // Consume synchronously before the first suspension, including a second click in the same event loop.
        pending = nil
        layer = .grid
        phase = .validating
        let gate = PhotoSubmissionGate()
        submission = gate
        let service = ApprovedPhotoRemoval(approved: plan, providers: providers, adapters: writes) { [weak self] in
            guard gate.begin() else { return false }
            Task { @MainActor in
                if self?.session == plan.scanID, self?.phase == .validating { self?.phase = .removing }
            }
            return true
        }
        let task = Task { try? await service.remove(plan) }
        cleanup = task
        let result = await task.value
        if let result {
            let entry = PhotoHistoryEntry(result)
            if let store = coordinator?.historyStore {
                do { try await store.recordHistory(entry) }
                catch { historyFailed = true }
            } else if persistent { historyFailed = true }
            else if session == plan.scanID { history = Array(([entry] + history).prefix(30)) }
        }
        guard session == plan.scanID else { return }
        cleanup = nil
        submission = nil
        report = result
        clearSelection()
        phase = .ready
        await scan()
    }
}
