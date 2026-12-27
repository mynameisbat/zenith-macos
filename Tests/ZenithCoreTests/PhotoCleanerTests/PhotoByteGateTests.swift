import Foundation
import Synchronization
import Testing
@testable import ZenithCore

@Suite("Clean Photos: the gate between PhotoKit and the reader")
struct PhotoByteGateTests {
    @Test("CP-READ-02: a full gate holds the producer back, never holds more than its limit, and loses nothing")
    func holdsBack() async {
        let gate = PhotoByteGate(limit: 10)
        let held = Mutex((now: 0, most: 0))
        let (stream, output) = AsyncStream<Int>.makeStream()
        DispatchQueue.global().async {
            for piece in 0..<200 {
                guard gate.enter(4) else { break }
                held.withLock { $0.now += 4; $0.most = max($0.most, $0.now) }
                output.yield(piece)
            }
            output.finish()
        }
        var read: [Int] = []
        for await piece in stream {
            read.append(piece)
            held.withLock { $0.now -= 4 }
            gate.leave(4)
        }
        #expect(read == Array(0..<200))
        #expect(held.withLock { $0.most } <= 10)
    }

    @Test("CP-READ-03: a piece larger than the limit passes an empty gate")
    func largePiece() {
        let gate = PhotoByteGate(limit: 10, patience: .milliseconds(20))
        #expect(gate.enter(50))
        #expect(!gate.enter(1))
        gate.leave(50)
        #expect(gate.enter(1))
    }

    @Test("CP-READ-04: a reader that stops taking data, or a read that ends, lets the producer go")
    func givesUp() async {
        let stuck = PhotoByteGate(limit: 1, patience: .milliseconds(20))
        #expect(stuck.enter(1))
        #expect(!stuck.enter(1))

        let ended = PhotoByteGate(limit: 1, patience: .seconds(60))
        #expect(ended.enter(1))
        let answer = await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: ended.enter(1)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { ended.close() }
        }
        #expect(!answer)
        #expect(!ended.enter(1))
    }
}
