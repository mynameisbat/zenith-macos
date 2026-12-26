import Foundation
import Synchronization

/// Sends the latest of a stream of values, never every one: what a slider drag needs when each send takes a tenth of a
/// second and a display stores each one it is given.
///
/// `submit` only keeps the newest value. A drain on `queue` takes it, performs it, and goes round again only if a newer
/// value arrived meanwhile, no sooner than `minInterval` after the last one started. A value submitted as final (the
/// drag ended) does not wait for that interval: it goes out as soon as the one in flight is done.
final class CoalescedWriter<Value: Sendable>: Sendable {
    private struct State {
        var pending: Value?
        var isDraining = false
        var scheduled: DispatchWorkItem?
        var lastStart: DispatchTime?
        var idleWaiters: [CheckedContinuation<Void, Never>] = []
    }

    private let queue: DispatchQueue
    private let minInterval: TimeInterval
    private let perform: @Sendable (Value) -> Void
    private let state = Mutex(State())

    init(queue: DispatchQueue, minInterval: TimeInterval, perform: @escaping @Sendable (Value) -> Void) {
        self.queue = queue
        self.minInterval = minInterval
        self.perform = perform
    }

    func submit(_ value: Value, isFinal: Bool = false) {
        let next: (work: DispatchWorkItem, deadline: DispatchTime)? = state.withLock { state in
            state.pending = value
            // A drain already running picks the new value up when it finishes; one waiting out its interval is brought
            // forward for a final value.
            guard !state.isDraining else { return nil }
            if state.scheduled != nil, !isFinal { return nil }
            state.scheduled?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.drain() }
            state.scheduled = work
            return (work, isFinal ? DispatchTime.now() : nextDeadline(after: state.lastStart))
        }
        if let next { queue.asyncAfter(deadline: next.deadline, execute: next.work) }
    }

    /// Returns once nothing is pending or in flight.
    func flush() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let isIdle = state.withLock { state in
                if state.pending == nil, !state.isDraining, state.scheduled == nil { return true }
                state.idleWaiters.append(continuation)
                return false
            }
            if isIdle { continuation.resume() }
        }
    }

    private func nextDeadline(after lastStart: DispatchTime?) -> DispatchTime {
        guard let lastStart else { return .now() }
        return max(.now(), lastStart + minInterval)
    }

    private func drain() {
        let value = state.withLock { state in
            state.scheduled = nil
            state.isDraining = true
            let value = state.pending
            state.pending = nil
            state.lastStart = .now()
            return value
        }

        if let value { perform(value) }

        let (next, waiters) = state.withLock { state -> ((work: DispatchWorkItem, deadline: DispatchTime)?, [CheckedContinuation<Void, Never>]) in
            state.isDraining = false
            guard state.pending != nil else {
                let waiters = state.idleWaiters
                state.idleWaiters = []
                return (nil, waiters)
            }
            let work = DispatchWorkItem { [weak self] in self?.drain() }
            state.scheduled = work
            return ((work, nextDeadline(after: state.lastStart)), [])
        }
        if let next { queue.asyncAfter(deadline: next.deadline, execute: next.work) }
        waiters.forEach { $0.resume() }
    }
}
