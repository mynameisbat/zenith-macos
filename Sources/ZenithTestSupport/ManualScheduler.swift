import Foundation
import ZenithCore

/// A scheduler whose clock only moves when a test calls `advance(by:)`.
@MainActor
public final class ManualScheduler: DelayScheduling {
    private final class Entry: ScheduledAction {
        let fireAt: TimeInterval
        let action: @MainActor @Sendable () -> Void
        var isCancelled = false

        init(fireAt: TimeInterval, action: @escaping @MainActor @Sendable () -> Void) {
            self.fireAt = fireAt
            self.action = action
        }

        func cancel() { isCancelled = true }
    }

    public private(set) var now: TimeInterval = 0
    private var entries: [Entry] = []

    public init() {}

    /// Actions scheduled and not yet run or cancelled.
    public var pendingCount: Int {
        entries.filter { !$0.isCancelled }.count
    }

    public func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> ScheduledAction {
        let entry = Entry(fireAt: now + seconds, action: action)
        entries.append(entry)
        return entry
    }

    /// Moves the clock forward and runs, in order, everything that is due.
    public func advance(by seconds: TimeInterval) {
        now += seconds
        while let next = entries.filter({ !$0.isCancelled && $0.fireAt <= now }).min(by: { $0.fireAt < $1.fireAt }) {
            entries.removeAll { $0 === next }
            next.action()
        }
        entries.removeAll { $0.isCancelled }
    }
}
