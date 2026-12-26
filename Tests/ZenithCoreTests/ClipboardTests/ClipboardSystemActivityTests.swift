import Testing
import Foundation
import AppKit
import Synchronization
@testable import ZenithCore
import ZenithTestSupport

@MainActor
@Suite("Clipboard while nobody can see the screen")
struct ClipboardSystemActivityTests {
    private final class Copies: Sendable {
        let texts = Mutex<[String]>([])
        var all: [String] { texts.withLock { $0 } }
    }

    private func makeMonitor() -> (PasteboardMonitor, NSPasteboard, Copies) {
        let pasteboard = NSPasteboard.withUniqueName()
        let monitor = PasteboardMonitor(pasteboard: pasteboard)
        let copies = Copies()
        monitor.startMonitoring { item in copies.texts.withLock { $0.append(item.plainTextContent ?? "") } }
        return (monitor, pasteboard, copies)
    }

    private func put(_ text: String, on pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    @Test("CSA-01: Polling drops from 0.5 s to 5 s, after one look for the copy just made; on return it looks at once")
    func testSlowsDown() async {
        let (monitor, pasteboard, copies) = makeMonitor()
        defer { monitor.stopMonitoring(); pasteboard.releaseGlobally() }
        #expect(monitor.activePollingInterval == 0.5)

        put("before the lock", on: pasteboard)
        monitor.setSystemVisible(false)
        #expect(monitor.activePollingInterval == 5)
        #expect(await waitUntil { copies.all == ["before the lock"] })

        put("over ssh", on: pasteboard)
        monitor.setSystemVisible(true)
        #expect(monitor.activePollingInterval == 0.5)
        #expect(await waitUntil { copies.all == ["before the lock", "over ssh"] })
    }

    @Test("CSA-02: Clear-on-lock keeps the copy the poll had not seen in the history, then empties the clipboard")
    func testClearOnLock() async {
        let (monitor, pasteboard, copies) = makeMonitor()
        defer { monitor.stopMonitoring(); pasteboard.releaseGlobally() }
        let settings = ClipboardPrivacySettings(userDefaults: TestDefaults.make("clipboard-lock-\(UUID().uuidString)")!, monitor: nil)
        settings.clearOnLock = true
        let events = FakeSystemSessionEvents()
        let controller = ClipboardAutoClearController(
            settings: settings, pasteboard: monitor, scheduler: ManualScheduler(),
            lockEvents: SystemSessionLockObserver(events: events))
        controller.start(observing: monitor)
        defer { controller.stop(observing: monitor) }

        put("last copy", on: pasteboard)
        events.send(.screensSlept)   // not a lock: nothing is cleared
        #expect(pasteboard.string(forType: .string) == "last copy")
        events.send(.screenLocked)
        #expect(pasteboard.string(forType: .string) == nil)
        #expect(await waitUntil { copies.all == ["last copy"] })
    }
}
