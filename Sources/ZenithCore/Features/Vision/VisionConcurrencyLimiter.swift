import Foundation
import Synchronization

/// An actor-based concurrency limiter that restricts parallel Vision framework inferences.
///
/// Under burst capture conditions (e.g., hotkey spam or multi-display snapshots), running unthrottled
/// Vision neural network tasks can saturate the Apple Neural Engine and GPU, causing thermal throttling
/// and high memory watermarks. `VisionConcurrencyLimiter` caps active concurrent executions to a safe limit.
public actor VisionConcurrencyLimiter {
    /// Maximum concurrent operations permitted.
    public let maxConcurrentTasks: Int

    /// Current number of actively running tasks.
    private var activeCount: Int = 0

    // Admission, hand-off and cancellation are serialized by this actor.
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }
    private var waiters: [Waiter] = []

    /// Compatibility property for max concurrency limit.
    public var maxConcurrent: Int {
        maxConcurrentTasks
    }

    /// Initializes a new concurrency limiter with the specified maximum concurrent task count.
    /// - Parameter maxConcurrentTasks: The maximum number of simultaneous Vision tasks (default: 2).
    public init(maxConcurrentTasks: Int = 2) {
        self.maxConcurrentTasks = max(1, maxConcurrentTasks)
    }

    /// The number of currently executing tasks holding permits.
    public var activeTaskCount: Int {
        activeCount
    }

    /// The number of tasks suspended and waiting for an execution permit.
    public var waitingTaskCount: Int {
        waiters.count
    }

    /// Acquires a concurrency permit, suspending cooperatively if the concurrency ceiling has been reached.
    ///
    /// If the enclosing task is cancelled before or while waiting, throws `CancellationError`
    /// without consuming or leaking a permit.
    public func acquire() async throws {
        try Task.checkCancellation()

        if activeCount < maxConcurrentTasks {
            activeCount += 1
            return
        }

        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiters.append(Waiter(id: waiterID, continuation: continuation))
            }
        } onCancel: {
            Task { await self.cancelWaiter(waiterID) }
        }
        // A release may win the race with cancelWaiter and transfer us a permit.
        if Task.isCancelled {
            release()
            throw CancellationError()
        }
    }

    private func cancelWaiter(_ id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }

    public func release() {
        if waiters.isEmpty {
            activeCount = max(0, activeCount - 1)
        } else {
            waiters.removeFirst().continuation.resume()
        }
    }

    public func withPermit<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        let result: T
        do {
            result = try await operation()
        } catch {
            try Task.checkCancellation()
            throw error
        }
        try Task.checkCancellation()
        return result
    }

    /// Keep synchronous Vision work off Swift's cooperative executors. Once perform starts,
    /// drain it before reusing its slot. Cancellation never calls into a live VNRequest.
    func withInference<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await withPermit {
            let cancelled = Mutex(false)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        let result = Result {
                            guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
                            return try autoreleasepool(invoking: operation)
                        }
                        continuation.resume(with: result)
                    }
                }
            } onCancel: {
                cancelled.withLock { $0 = true }
            }
        }
    }
}
