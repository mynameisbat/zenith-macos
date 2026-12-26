import Testing
import Foundation
import Synchronization
@testable import ZenithCore
import ZenithTestSupport

@MainActor
@Suite("System activity: nothing is polled while nobody can see the screen")
struct SystemActivityTests {
    private func makeActivity() -> (SystemActivity, FakeSystemSessionEvents, () -> [Bool]) {
        let events = FakeSystemSessionEvents()
        let activity = SystemActivity(events: events)
        final class Log { var changes: [Bool] = [] }
        let log = Log()
        activity.addObserver { log.changes.append($0) }
        activity.start()
        return (activity, events, { log.changes })
    }

    @Test("SA-01: Lock, sleeping displays and a switched-out session hide the screen; each sign of use ends that")
    func testStates() {
        let (activity, events, changes) = makeActivity()
        for hides in [SystemSessionEvent.screenLocked, .screensSlept, .sessionResigned] {
            for returns in [SystemSessionEvent.screenUnlocked, .screensWoke, .sessionBecameActive] {
                events.send(hides)
                #expect(!activity.isVisible)
                events.send(returns)   // not necessarily the matching one: a missed "unlocked" must not leave it asleep
                #expect(activity.isVisible)
            }
            events.send(hides)
            activity.noteUse()
            #expect(activity.isVisible)
        }
        #expect(changes().count == 24)

        activity.noteUse()
        events.send(.willSleep)
        #expect(changes().count == 24, "nothing changed, nothing is told")
    }

    @Test("SA-02: The pointer poll has no timer while suspended, and one again after")
    func testPointerTimer() {
        final class Timers { var live: [TimeInterval] = []; var started = 0 }
        let timers = Timers()
        let timer = IslandPointerTimer { interval, _ in
            timers.started += 1
            timers.live.append(interval)
            return { timers.live.removeAll { $0 == interval } }
        }
        timer.run(every: 0.1) {}
        timer.run(every: 0.1) {}
        #expect(timers.live == [0.1] && timers.started == 1)
        timer.run(every: 0.5) {}
        #expect(timers.live == [0.5])

        timer.suspend()
        timer.run(every: 0.1) {}
        #expect(timers.live.isEmpty, "two to ten wake-ups a second before, none now")
        timer.resume()
        timer.run(every: 0.1) {}
        #expect(timers.live == [0.1])
    }

    @Test("SA-03: The player card shows no position while the screen is not visible")
    func testPlaybackPosition() {
        let island = ZenithIslandState()
        island.nowPlayingTrack = NowPlayingTrack(app: .spotify, title: "A", artist: "B", duration: 60)
        island.open()
        #expect(island.showsPlaybackPosition)
        island.isSystemVisible = false
        #expect(!island.showsPlaybackPosition)
    }

    @Test("SA-04: A page's refresh runs at once while visible and not at all otherwise")
    func testRefresh() async {
        final class Count { var value = 0 }
        let count = Count()
        await refreshWhileVisible(false, every: .milliseconds(5)) { count.value += 1 }
        #expect(count.value == 0)
        let loop = Task { await refreshWhileVisible(true, every: .seconds(60)) { count.value += 1 } }
        #expect(await waitUntil { count.value == 1 })
        loop.cancel()
        await loop.value
        #expect(count.value == 1)
    }

    @Test("SA-05: Hidden for full screen, the pointer is read twice a second at most and no monitors are wanted")
    func testHiddenIsland() {
        let zone = CGRect(x: 0, y: 0, width: 100, height: 100)
        var watch = IslandPointerWatch()
        var readings = 0
        var time: TimeInterval = 0
        while time < 10 {
            let decision = watch.sample(
                location: CGPoint(x: 50, y: Double(readings % 2)), zone: zone, isEngaged: true, isHidden: true, now: time)
            #expect(!decision.wantsEventMonitors)
            time += decision.nextInterval
            readings += 1
        }
        #expect(readings == 20, "100 before, with a moving pointer")

        let shown = watch.sample(location: CGPoint(x: 1, y: 1), zone: zone, isEngaged: false, now: time)
        #expect(shown.wantsEventMonitors && shown.nextInterval == IslandPointerWatch.movingInterval)
    }
}

@MainActor
@Suite("Power source: the registry is read only for a notice that shows it")
struct PowerSourceReadingTests {
    private final class Battery: Sendable {
        let state = Mutex((plugged: false, percent: 50, registryReads: 0))

        func read(_ includingRegistry: Bool) -> BatteryTelemetry {
            state.withLock {
                if includingRegistry { $0.registryReads += 1 }
                return BatteryTelemetry(
                    hasBattery: true, percentage: $0.percent, isCharging: $0.plugged, isPluggedIn: $0.plugged,
                    wattage: includingRegistry ? 67 : nil, healthPercent: includingRegistry ? 91 : nil)
            }
        }
    }

    @Test("PWR-01: Unchanged and on-battery events read no registry; plugging in and a full charge read it once")
    func testRegistryReads() {
        let battery = Battery()
        let island = ZenithIslandState()
        let service = PowerSourceMonitorService(islandState: island, bluetoothProvider: { [] }, readBattery: { battery.read($0) })

        for _ in 0..<10 { service.evaluatePowerSourceChange() }
        #expect(battery.state.withLock { $0.registryReads } == 0, "ten before")

        battery.state.withLock { $0.plugged = true }
        service.evaluatePowerSourceChange()
        #expect(battery.state.withLock { $0.registryReads } == 1)
        #expect(island.activeAlert?.subtitle == String(localized: "\(67)W Charger"))

        battery.state.withLock { $0.percent = 80 }
        for _ in 0..<10 { service.evaluatePowerSourceChange() }
        #expect(battery.state.withLock { $0.registryReads } == 2)
        #expect(island.activeAlert?.subtitle == String(localized: "Health: \(91)% Maximum Capacity"))
    }
}
