import Foundation
import Observation
import Synchronization

/// A single recorded cleaning operation.
public struct CleaningRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let operationName: String
    public let bytesFreed: Int64
    public let itemCount: Int

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        operationName: String,
        bytesFreed: Int64,
        itemCount: Int = 1
    ) {
        self.id = id
        self.timestamp = timestamp
        self.operationName = operationName
        self.bytesFreed = bytesFreed
        self.itemCount = itemCount
    }
}

/// Tracks historical space savings, cleaning sessions, and audit log metrics across Zenith.
@Observable
public final class SystemCleaningHistoryTracker: Sendable {
    public static let shared = SystemCleaningHistoryTracker()

    private struct State {
        var totalBytesFreed: Int64 = 0
        var totalSessions: Int = 0
        var recentRecords: [CleaningRecord] = []
    }

    @ObservationIgnored private let state: Mutex<State>
    /// Serializes writers, so what is saved is what was written last. Apart from `state`: saving posts a
    /// notification, and whoever hears it may read the totals.
    @ObservationIgnored private let writing = Mutex<Void>(())
    // SAFETY: UserDefaults is documented as thread-safe; the SDK only does not mark it Sendable.
    @ObservationIgnored private nonisolated(unsafe) let defaults: UserDefaults
    private let recordsKey = "zenith_cleaning_history_records"
    private let totalBytesKey = "zenith_cleaning_history_total_bytes"
    private let totalSessionsKey = "zenith_cleaning_history_total_sessions"

    public var totalBytesFreed: Int64 {
        access(keyPath: \.totalBytesFreed)
        return state.withLock { $0.totalBytesFreed }
    }

    public var totalSessions: Int {
        access(keyPath: \.totalSessions)
        return state.withLock { $0.totalSessions }
    }

    public var recentRecords: [CleaningRecord] {
        access(keyPath: \.recentRecords)
        return state.withLock { $0.recentRecords }
    }

    public init(defaults: UserDefaults = .standard) {
        var loaded = State()
        loaded.totalBytesFreed = defaults.object(forKey: totalBytesKey) as? Int64 ?? 0
        loaded.totalSessions = defaults.integer(forKey: totalSessionsKey)
        if let data = defaults.data(forKey: recordsKey),
           let decoded = try? JSONDecoder().decode([CleaningRecord].self, from: data) {
            loaded.recentRecords = decoded
        }
        self.state = Mutex(loaded)
        self.defaults = defaults
    }

    /// Records a new completed cleaning operation and updates persistent metrics.
    public func record(operationName: String, bytesFreed: Int64, itemCount: Int = 1) {
        guard bytesFreed > 0 else { return }

        writing.withLock { _ in
            let newRecord = CleaningRecord(
                operationName: operationName,
                bytesFreed: bytesFreed,
                itemCount: itemCount
            )

            let new = state.withLock { state -> State in
                state.recentRecords.insert(newRecord, at: 0)
                // Retain last 100 historical sessions
                if state.recentRecords.count > 100 {
                    state.recentRecords = Array(state.recentRecords.prefix(100))
                }
                state.totalBytesFreed += bytesFreed
                state.totalSessions += 1
                return state
            }

            // Persist
            defaults.set(new.totalBytesFreed, forKey: totalBytesKey)
            defaults.set(new.totalSessions, forKey: totalSessionsKey)
            if let data = try? JSONEncoder().encode(new.recentRecords) {
                defaults.set(data, forKey: recordsKey)
            }
        }
        announceChange()
    }

    /// Clears historical audit records while preserving cumulative space freed metrics.
    public func clearHistory(resetCumulative: Bool = false) {
        writing.withLock { _ in
            state.withLock { state in
                state.recentRecords = []
                if resetCumulative {
                    state.totalBytesFreed = 0
                    state.totalSessions = 0
                }
            }
            defaults.removeObject(forKey: recordsKey)

            if resetCumulative {
                defaults.removeObject(forKey: totalBytesKey)
                defaults.removeObject(forKey: totalSessionsKey)
            }
        }
        announceChange()
    }

    /// Observers hear of a change on the main thread, at once when it was made there.
    private func announceChange() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.announceChange() }
            return
        }
        withMutation(keyPath: \.totalBytesFreed) {}
        withMutation(keyPath: \.totalSessions) {}
        withMutation(keyPath: \.recentRecords) {}
    }

    // MARK: - Formatters

    public var formattedTotalFreed: String {
        formatBytes(totalBytesFreed)
    }

    public var summaryHeadline: String {
        if totalSessions == 0 {
            return String(localized: "No cleaning sessions recorded yet")
        }
        if totalSessions == 1 {
            return String(localized: "Zenith has freed \(formattedTotalFreed) on this Mac across 1 session")
        }
        return String(localized: "Zenith has freed \(formattedTotalFreed) on this Mac across \(totalSessions) sessions")
    }

    public func formatBytes(_ bytes: Int64) -> String {
        let bcf = ByteCountFormatter()
        bcf.allowedUnits = [.useAll]
        bcf.countStyle = .file
        return bcf.string(fromByteCount: bytes)
    }
}
