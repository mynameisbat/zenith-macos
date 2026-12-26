import Foundation
import Synchronization
import Testing
import ZenithFoundation

@Suite("Command cancellation")
struct CommandCancellationTests {
    private final class Counter: Sendable {
        private let value = Mutex(0)
        var count: Int { value.withLock { $0 } }
        func add() { value.withLock { $0 += 1 } }
    }

    @Test("The handler runs once, however often the command is cancelled")
    func cancelTwice() {
        let cancellation = CommandCancellation()
        let calls = Counter()
        cancellation.onCancel { calls.add() }
        #expect(!cancellation.isCancelled)
        #expect(calls.count == 0)

        cancellation.cancel()
        cancellation.cancel()

        #expect(cancellation.isCancelled)
        #expect(calls.count == 1)
    }

    @Test("A handler set after cancelling runs at once")
    func lateHandler() {
        let cancellation = CommandCancellation()
        cancellation.cancel()
        let calls = Counter()
        cancellation.onCancel { calls.add() }
        #expect(calls.count == 1)
    }
}
