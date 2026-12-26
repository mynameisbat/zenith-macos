import Foundation

extension PhotoCleanerModel {
    package func loadHistory() async {
        guard page == .history else { return }
        let request = UUID()
        historyRequest = request
        if coordinator == nil, persistent {
            let created = await Task.detached { PhotoScanCoordinator.indexed() }.value
            guard request == historyRequest else { return }
            if coordinator == nil { coordinator = created }
        }
        guard let store = coordinator?.historyStore else { historyFailed = persistent; return }
        do {
            let records = try await store.history()
            guard request == historyRequest else { return }
            history = records
        } catch { historyFailed = true }
    }

    package func clearHistory() async {
        guard page == .history, !busy else { return }
        historyRequest = UUID()
        do {
            if let store = coordinator?.historyStore { try await store.clearHistory() }
            else if persistent { historyFailed = true; return }
            history = []
            historyFailed = false
        } catch { historyFailed = true }
    }

    package func refreshSettings() async {
        guard !busy else { return }
        let token = session
        var states: [PhotoSourceID: PhotoAccessStatus] = [:]
        for source in providers {
            switch await source.authorization() {
            case .authorized: states[source.id] = .authorized
            case .limited: states[source.id] = .limited
            case .restricted where source.id.isFolder: states[source.id] = .unavailable
            case .denied, .restricted: states[source.id] = .denied
            default: states[source.id] = .unavailable
            }
        }
        guard session == token, !busy else { return }
        access = states
        await prepareCoordinator()
        let bytes = try? await coordinator?.storageBytes()
        if session == token, !busy { cacheBytes = bytes }
    }

    package func clearAnalysisCache() async {
        guard page == .settings, !busy, layer == .grid else { return }
        resetResults()
        let token = session
        phase = .authorizing
        await prepareCoordinator()
        guard token == session else { return }
        let bytes = try? await coordinator?.storageBytes(clear: true)
        guard token == session else { return }
        cacheBytes = bytes
        if bytes == nil { notice = .cache }
        phase = .ready
    }
}
