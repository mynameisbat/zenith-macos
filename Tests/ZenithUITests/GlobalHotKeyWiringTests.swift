import Foundation
import Testing
import ZenithCore
import ZenithTestSupport
@testable import ZenithUI

/// Registered with a simulated Carbon: no real shortcut is taken, and none is pressed.
@MainActor
@Suite("GlobalHotKeyWiringTests")
struct GlobalHotKeyWiringTests {
    private let actions: [HotKeyDefinition] = [
        .defaultClipboard, .defaultAreaCapture, .defaultFullscreenCapture, .defaultOCR, .defaultCommandPalette,
        .defaultSnippetsMenu, .defaultRecordScreen, .defaultScrollingCapture, .defaultPinArea
    ]

    private final class Notices {
        var shown: [String] = []
    }

    private func register(_ carbon: SimulatedCarbonBackend, _ notices: Notices) throws -> HotKeyManager {
        let defaults = try #require(TestDefaults.make("hotkey-wiring.\(UUID().uuidString)"))
        let manager = HotKeyManager(backend: carbon)
        let configurator = HotKeyConfigurator(store: SettingsStore(userDefaults: defaults), manager: manager)
        GlobalHotKeyWiring.register(with: configurator) { message, _ in
            notices.shown.append(String(localized: message))
        }
        return manager
    }

    @Test("Every global action gets a shortcut of its own, and nothing is reported")
    func everyAction() async throws {
        let carbon = SimulatedCarbonBackend()
        let notices = Notices()
        let manager = try register(carbon, notices)
        for action in actions {
            #expect(manager.isRegistered(id: action.id), "\(action.name)")
        }
        #expect(carbon.registeredRefsCount == actions.count)
        for _ in 0..<20 { await Task.yield() }
        #expect(notices.shown.isEmpty)
        withExtendedLifetime(manager) {}
    }

    @Test("A combination another app holds is named to the user; the rest still work")
    func taken() async throws {
        let carbon = SimulatedCarbonBackend()
        carbon.failingKeyCodes = [HotKeyDefinition.defaultOCR.keyCode]
        let notices = Notices()
        let manager = try register(carbon, notices)
        #expect(await waitUntil { !notices.shown.isEmpty })
        #expect(notices.shown.count == 1)
        #expect(notices.shown.first?.contains(HotKeyDefinition.defaultOCR.keyEquivalent) == true)
        #expect(!manager.isRegistered(id: HotKeyDefinition.defaultOCR.id))
        #expect(manager.isRegistered(id: HotKeyDefinition.defaultClipboard.id))
    }
}
