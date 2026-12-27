import Foundation
import Testing
import ZenithTestSupport
@testable import ZenithCore

@Suite("CountdownTickerTests")
@MainActor
struct CountdownTickerTests {
    /// Sleeps until the test ends the wait.
    @MainActor
    private final class Naps {
        private(set) var waits: [Duration] = []
        private var sleepers: [CheckedContinuation<Void, Never>] = []

        func sleep(_ duration: Duration) async {
            waits.append(duration)
            await withCheckedContinuation { sleepers.append($0) }
        }

        func wakeAll() {
            let due = sleepers
            sleepers = []
            due.forEach { $0.resume() }
        }
    }

    /// The countdown a test moves by hand.
    @MainActor
    private final class Countdown {
        var left: TimeInterval = 3_600
        var ticks = 0
    }

    @Test("CT-01: once a second while visible, one sleep to the end while not, and up to date on return")
    func rhythm() async throws {
        let naps = Naps()
        let ticker = CountdownTicker(sleep: { await naps.sleep($0) })
        let countdown = Countdown()
        ticker.start(remaining: { countdown.left }, tick: { countdown.ticks += 1 })
        #expect(await waitUntil { naps.waits == [.seconds(1)] })

        countdown.left = 3_599
        naps.wakeAll()
        #expect(await waitUntil { naps.waits.count == 2 })
        #expect(countdown.ticks == 1 && naps.waits.last == .seconds(1))

        // Locked: one wait for the rest of the hour instead of 3,599 of a second.
        ticker.setSystemVisible(false)
        #expect(await waitUntil { naps.waits.count == 3 })
        #expect(naps.waits.last == .seconds(3_599))
        #expect(countdown.ticks == 1)

        countdown.left = 600
        ticker.setSystemVisible(true)
        #expect(countdown.ticks == 2, "brought up to date at once")
        #expect(await waitUntil { naps.waits.count == 4 })
        #expect(naps.waits.last == .seconds(1))

        ticker.stop()
        #expect(!ticker.isRunning)
        naps.wakeAll()
        try await Task.sleep(for: .milliseconds(20))
        #expect(countdown.ticks == 2 && naps.waits.count == 4, "nothing runs after stop")
    }

    @Test("CT-02: a countdown that ends while nobody can see the screen ends then, and is not started again")
    func endsWhileHidden() async throws {
        let naps = Naps()
        let ticker = CountdownTicker(sleep: { await naps.sleep($0) })
        ticker.setSystemVisible(false)
        var ends = 0
        ticker.start(remaining: { 90 }, tick: { [weak ticker] in
            ends += 1
            ticker?.stop()
        })
        #expect(await waitUntil { naps.waits == [.seconds(90)] })
        naps.wakeAll()
        #expect(await waitUntil { ends == 1 })
        ticker.setSystemVisible(true)
        #expect(ends == 1 && !ticker.isRunning)
        #expect(naps.waits.count == 1)
    }

    @Test("CT-03: Keep Awake lets the Mac sleep on time although the screen is locked")
    func keepAwakeEnds() async throws {
        let assertions = RecordingPowerAssertionProvider()
        let defaults = try #require(TestDefaults.make("ct03"))
        let service = KeepAwakeService(
            settings: KeepAwakeSettings(userDefaults: defaults), assertions: assertions, island: nil
        )
        service.setSystemVisible(false)
        service.start(.duration(0.2))
        #expect(service.isHoldingAssertion)
        #expect(await waitUntil { !service.isActive })
        #expect(!service.isHoldingAssertion)
    }
}
