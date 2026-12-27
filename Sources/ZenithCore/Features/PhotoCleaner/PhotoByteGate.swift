import Foundation
import Synchronization

/// Keeps PhotoKit from handing over an original faster than it is read.
///
/// PhotoKit reads a file and calls its handler in one loop, so making the handler wait slows that loop down: no part of
/// the photo is lost, and never more than `limit` bytes are held. Most photos fit and never wait.
final class PhotoByteGate: Sendable {
    private struct State {
        var held = 0
        var isClosed = false
    }

    private let state = Mutex(State())
    private let room = DispatchSemaphore(value: 0)
    private let limit: Int
    private let patience: DispatchTimeInterval

    /// `patience` is how long a full gate waits for the reader to take anything at all.
    init(limit: Int = 64 * 1_024 * 1_024, patience: DispatchTimeInterval = .seconds(10)) {
        self.limit = limit
        self.patience = patience
    }

    /// Called on PhotoKit's queue before `count` bytes are handed over; waits while the gate is full. False when the
    /// read is over or the reader has stopped taking data: the whole read must fail then, never go on with a gap.
    func enter(_ count: Int) -> Bool {
        while true {
            let answer: Bool? = state.withLock { state in
                if state.isClosed { return false }
                // A single piece larger than the limit still goes through once nothing else is held.
                guard state.held == 0 || state.held + count <= limit else { return nil }
                state.held += count
                return true
            }
            if let answer { return answer }
            if room.wait(timeout: .now() + patience) == .timedOut { return false }
        }
    }

    /// Called by the reader once it has taken `count` bytes.
    func leave(_ count: Int) {
        state.withLock { $0.held -= count }
        room.signal()
    }

    /// Lets a waiting handler go; nothing enters afterwards.
    func close() {
        state.withLock { $0.isClosed = true }
        room.signal()
    }
}
