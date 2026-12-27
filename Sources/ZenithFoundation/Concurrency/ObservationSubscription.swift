import Observation
import Synchronization

/// Follows `@Observable` state from code outside views, the way a Combine sink did. Built on
/// `withContinuousObservation(options: .didSet)`.
///
/// - `onChange` runs on the main actor, after the value has changed, in a later main-actor job: never inside the
///   mutating call, and blocks already queued on the main thread may run before it. The one exception is
///   `emitInitial: true`, whose first call happens inside `observe`.
/// - Several changes made before that job runs are delivered once, with the latest value.
/// - A value equal to the last one delivered (or, at the start, to the value when subscribing) is skipped.
/// - A change made right after subscribing is delivered.
/// - `onChange` runs outside the tracking, so what it reads does not become part of what is observed.
/// - Nothing arrives after `cancel()` or after the subscription is released; releasing it also releases both closures.
///   An object that keeps its own subscription must capture itself weakly in them, or neither is ever freed.
@MainActor
package final class ObservationSubscription {
    private var token: ObservationTracking.Token?
    private var isCancelled = false

    private init() {}

    package func cancel() {
        isCancelled = true
        token.take()?.cancel()
    }

    /// Calls `onChange` when what `value` returns changes. With `emitInitial`, also once right away.
    package static func observe<Value: Equatable & Sendable>(
        emitInitial: Bool = false,
        _ value: @escaping @MainActor () -> Value,
        onChange: @escaping @MainActor (Value) -> Void
    ) -> ObservationSubscription {
        let subscription = ObservationSubscription()
        // Read here: the first tracked call only comes later and would miss a change made in between.
        var last = value()
        if emitInitial { onChange(last) }
        subscription.token = withContinuousObservation(options: .didSet) { @MainActor [weak subscription] _ in
            guard let subscription, !subscription.isCancelled else { return }
            let current = value()
            guard current != last else { return }
            last = current
            subscription.deliver { onChange(current) }
        }
        return subscription
    }

    /// Calls `onChange` when anything `read` reads is set. There is no value to compare, so only `@Observable`'s own
    /// check keeps an equal value from counting.
    package static func observe(
        _ read: @escaping @MainActor () -> Void,
        onChange: @escaping @MainActor () -> Void
    ) -> ObservationSubscription {
        let subscription = ObservationSubscription()
        // Notices a change made before the first tracked call, which would otherwise be folded into it.
        let changedEarly = Flag()
        withObservationTracking(read) { changedEarly.value.store(true, ordering: .relaxed) }
        subscription.token = withContinuousObservation(options: .didSet) { @MainActor [weak subscription] event in
            guard let subscription, !subscription.isCancelled else { return }
            read()
            if event.kind == .initial, !changedEarly.value.load(ordering: .relaxed) { return }
            subscription.deliver(onChange)
        }
        return subscription
    }

    /// Runs `change` in its own job: called directly, what it reads would be tracked too.
    private func deliver(_ change: @escaping @MainActor () -> Void) {
        Task { @MainActor [weak self] in
            guard let self, !self.isCancelled else { return }
            change()
        }
    }

    private final class Flag: Sendable {
        let value = Atomic(false)
    }
}
