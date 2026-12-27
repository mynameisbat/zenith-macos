extension PhotoCleanerModel {
    package func navigate(_ page: Page) {
        guard !busy, layer == .grid else { return }
        confirmClearHistory = false
        confirmClearCache = false
        if (self.page == .videos) != (page == .videos) { resetResults() }
        if self.page == .settings || page == .settings || self.page == .history || page == .history || self.page.isCatalog || page.isCatalog || (self.page == .similar) != (page == .similar) {
            self.page = page
            rebuildGroups()
            return
        }
        if page != .duplicates && !policy.selected.isEmpty {
            discarded = policy.selected.count
            clearSelection()
        }
        self.page = page
        focus = groups.first?.members.first?.id
    }

    package func openPreview(_ id: PhotoAsset.ID) {
        guard assets[id] != nil, layer == .grid || layer == .compare else { return }
        previewOrigin = layer
        focus = id
        layer = .preview
    }

    package func compare(_ id: PhotoAsset.ID) {
        guard reviewingGroups, let index = positions[id] else { return }
        let group = groups[index]
        returnFocus = id
        let keeper = keeper(group)?.id
        focus = id == keeper ? group.members.first { $0.id != keeper }?.id : id
        layer = .compare
    }

    package func movePhoto(_ delta: Int) {
        if page.isCatalog {
            guard let index = browseItems.firstIndex(where: { $0.id == focus }) else { return }
            let n = browseItems.count
            focus = browseItems[(index + delta % n + n) % n].id
            return
        }
        guard reviewingGroups, let group = currentGroup else { return }
        let comparing = layer == .compare || (layer == .preview && previewOrigin == .compare)
        let items = group.members.filter { !comparing || $0.id != keeper(group)?.id }
        guard let index = items.firstIndex(where: { $0.id == focus }) else { return }
        focus = items[(index + delta + items.count) % items.count].id
    }

    package func moveGroup(_ delta: Int) {
        guard layer == .grid, let focus, let index = positions[focus], groups.indices.contains(index + delta) else { return }
        self.focus = groups[index + delta].members.first?.id
    }

    package func candidate(_ id: PhotoAsset.ID) {
        guard layer == .compare, let group = currentGroup, group.members.contains(where: { $0.id == id }),
              keeper(group)?.id != id else { return }
        focus = id
    }

    package func dismissReport() { report = nil }

    package func back() {
        pending = nil
        switch layer {
        case .preview: layer = previewOrigin
        case .compare: focus = returnFocus; layer = .grid
        case .confirmation: layer = .review
        case .review: layer = .grid
        case .grid: break
        }
    }
}
