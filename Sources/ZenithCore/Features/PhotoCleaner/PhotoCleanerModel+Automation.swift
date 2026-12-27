import Foundation

extension PhotoCleanerModel {
    /// A Shelf drop is an explicit request for these folders only. Never replace a pending review.
    package func scanDropped(_ urls: [URL]) async {
        guard !busy, layer == .grid, policy.selected.isEmpty, !urls.isEmpty else { return }
        let token = session
        let previous = phase
        phase = .authorizing
        let accepted = await Task.detached { [whitelist] in
            urls.compactMap { url in (try? FolderPhotoSource(root: url, whitelist: whitelist)).map { ($0, url) } }
        }.value
        guard token == session else { return }
        phase = previous
        guard !accepted.isEmpty else { notice = refused(.inaccessible); return }
        var folders: [PhotoSourceID: URL] = [:]
        var selected: [any PhotoSource] = []
        for (provider, url) in accepted where folders[provider.id] == nil {
            selected.append(provider)
            folders[provider.id] = url
        }
        replaceSources(selected, folders: folders)
        report = nil
        page = .duplicates
        await scan()
        if accepted.count != urls.count, !sources.isEmpty { notice = refused(.inaccessible) }
    }

    package func configureSchedule(_ frequency: PhotoFrequency, now: Date = Date()) async {
        guard !busy, layer == .grid else { return }
        if frequency == .off {
            automation.configure(.off, roots: [], now: now)
            return
        }
        guard !sources.isEmpty else { return }
        let previous = phase, token = session
        phase = .authorizing
        notice = nil
        defer { if token == session { phase = previous } }
        for provider in providers {
            let status = await provider.authorization()
            guard session == token else { return }
            guard status == .authorized else { notice = provider.id.isFolder ? refused(.inaccessible) : .denied; return }
        }
        let selection = sources, persist = automation.persistent
        do {
            let roots = try await Task.detached { try PhotoAutomation.capture(selection, persist: persist) }.value
            guard token == session else { return }
            automation.configure(frequency, roots: roots, now: now)
        } catch { if token == session { notice = .inaccessible } }
    }

    /// Resolve only the previously opted-in sources, without mounting volumes or requesting permissions.
    package func restoreSchedule() async {
        guard !busy, sources.isEmpty, automation.frequency != .off, automation.persistent else { return }
        let token = session, roots = automation.roots
        phase = .authorizing
        let resolved = await Task.detached { [whitelist] in
            roots.compactMap { try? PhotoAutomation.resolve($0, whitelist: whitelist) }
        }.value
        guard token == session else { return }
        phase = .ready
        guard resolved.count == roots.count else { notice = refused(.inaccessible); return }
        providers = resolved.map(\.0)
        sources = resolved.map { Source(id: $0.0.id, folder: $0.1) }
        await refreshAccess()
    }

    /// The controller invokes this on its timer. There is no submission or permission request in this path.
    @discardableResult
    package func runScheduled(at now: Date = Date()) async -> Int {
        guard let due = automation.next, now >= due, !busy, layer == .grid, policy.selected.isEmpty,
              page == .overview || page == .duplicates, report == nil, !Task.isCancelled else { return 0 }
        if sources.isEmpty { await restoreSchedule() }
        guard canScan, automation.next == due, sources.count == automation.roots.count,
              providers.allSatisfy({ automation.includes($0.id) }) else { return 0 }
        let token = session, previous = phase
        phase = .authorizing
        for source in providers {
            let status = await source.authorization()
            guard token == session else { return 0 }
            if status != .authorized {
                phase = previous
                if source.id.isFolder, status == .restricted {
                    notice = refused(.inaccessible)
                } else if case .limited = status {
                    await refreshAccess()
                    notice = .limited
                } else {
                    await remove(source.id)
                    notice = source.id.isFolder ? .inaccessible : .denied
                }
                return 0
            }
        }
        phase = previous
        guard !Task.isCancelled else { return 0 }
        automation.advance(now)
        await scan()
        guard phase == .finished, summary.errors == 0, summary.unverified == 0,
              notice == nil || notice == .cache, !Task.isCancelled else { return 0 }
        return automation.observe(exactGroups, analyses: analyses)
    }

    package func openScheduledResults() {
        guard !busy, layer == .grid, policy.selected.isEmpty else { return }
        navigate(.duplicates)
    }
}
