import Foundation

/// Something scheduled that can be called off.
public protocol ScheduledAction: AnyObject {
    func cancel()
}

/// Runs an action later on the main actor. The app uses `MainQueueScheduler`; tests use
/// `ManualScheduler` and move time forward themselves.
@MainActor
public protocol DelayScheduling: AnyObject {
    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> ScheduledAction
}

/// `DispatchQueue.main.asyncAfter`, cancellable.
@MainActor
public final class MainQueueScheduler: DelayScheduling {
    private final class Task: ScheduledAction {
        let item: DispatchWorkItem
        init(item: DispatchWorkItem) { self.item = item }
        func cancel() { item.cancel() }
    }

    public init() {}

    public func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void) -> ScheduledAction {
        let item = DispatchWorkItem {
            MainActor.assumeIsolated { action() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        return Task(item: item)
    }
}
