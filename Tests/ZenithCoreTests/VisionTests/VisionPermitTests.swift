import Foundation
import Testing
@testable import ZenithCore

@Suite("M12 Vision admission and cancellation", .serialized)
struct VisionPermitTests {
    @Test("ST-1: cancellation discards a late success and returns its permit")
    func lateSuccess() async throws {
        let limiter = VisionConcurrencyLimiter(maxConcurrentTasks: 1)
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let (resume, finish) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            try await limiter.withPermit {
                signal.yield()
                for await _ in resume { break }
                return 42
            }
        }
        for await _ in started { break }
        first.cancel()
        finish.finish()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(try await limiter.withPermit { 7 } == 7)
        #expect(await limiter.activeTaskCount == 0)
        #expect(await limiter.waitingTaskCount == 0)
    }

    @Test("ST-1: cancelled queue entries drain before release and survivors keep FIFO order")
    func cancelQueued() async throws {
        let limiter = VisionConcurrencyLimiter(maxConcurrentTasks: 1)
        try await limiter.acquire()
        let (order, record) = AsyncStream.makeStream(of: Int.self)
        var jobs = [Task<Void, Error>]()
        for index in 0..<40 {
            jobs.append(Task {
                try await limiter.withPermit { _ = record.yield(index) }
            })
            let deadline = ContinuousClock.now + .seconds(2)
            while await limiter.waitingTaskCount < index + 1 && ContinuousClock.now < deadline {
                await Task.yield()
            }
            try #require(await limiter.waitingTaskCount == index + 1)
        }
        for i in stride(from: 0, to: jobs.count, by: 2) { jobs[i].cancel() }
        for i in stride(from: 0, to: jobs.count, by: 2) {
            await #expect(throws: CancellationError.self) { try await jobs[i].value }
        }
        #expect(await limiter.waitingTaskCount == 20)
        await limiter.release()
        for i in stride(from: 1, to: jobs.count, by: 2) { try await jobs[i].value }
        record.finish()
        var result = [Int]()
        for await value in order { result.append(value) }
        #expect(result == Array(stride(from: 1, to: 40, by: 2)))
        #expect(await limiter.activeTaskCount == 0)
        #expect(await limiter.waitingTaskCount == 0)
    }
}

extension VisionPermitTests {
    @Test("ST-1: cancelling synchronous inference keeps capacity reserved until the worker returns")
    func workerCancellation() async throws {
        let limiter = VisionConcurrencyLimiter(maxConcurrentTasks: 1)
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let finish = DispatchSemaphore(value: 0)
        defer { finish.signal() }
        let first = Task {
            try await limiter.withInference {
                signal.yield()
                return finish.wait(timeout: .now() + 5) == .success
            }
        }
        for await _ in started { break }
        first.cancel()
        let next = Task { try await limiter.withInference { 17 } }
        let deadline = ContinuousClock.now + .seconds(2)
        while await limiter.waitingTaskCount == 0 && ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(await limiter.activeTaskCount == 1)
        #expect(await limiter.waitingTaskCount == 1)
        finish.signal()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(try await next.value == 17)
        #expect(await limiter.activeTaskCount == 0)
    }
}

extension VisionPermitTests {
    @Test("ST-1: cancellation wins over late worker errors, and later requests still run")
    func lateError() async throws {
        let limiter = VisionConcurrencyLimiter(maxConcurrentTasks: 1)
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let gate = DispatchSemaphore(value: 0)
        let job = Task {
            try await limiter.withInference { () -> Int in
                signal.yield()
                _ = gate.wait(timeout: .now() + 5)
                throw VisionEngineError.corruptData
            }
        }
        for await _ in started { break }
        job.cancel()
        gate.signal()
        await #expect(throws: CancellationError.self) { try await job.value }
        #expect(try await limiter.withInference { 3 } == 3)
        #expect(await limiter.activeTaskCount == 0)
    }
}
