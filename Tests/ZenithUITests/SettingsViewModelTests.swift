import Foundation
import Testing
import ZenithCore
import ZenithFoundation
import ZenithTestSupport
@testable import ZenithUI

/// Serialized: a requested pane is kept for the whole process.
@MainActor
@Suite("SettingsViewModelTests", .serialized)
struct SettingsViewModelTests {
    private struct Rig {
        let defaults: UserDefaults
        let store: SettingsStore
        let login = SimulatedLaunchAtLoginService()
        let carbon = SimulatedCarbonBackend()
        let manager: HotKeyManager
        let hotKeys: HotKeyConfigurator

        init() throws {
            defaults = try #require(TestDefaults.make("settings-vm.\(UUID().uuidString)"))
            store = SettingsStore(userDefaults: defaults)
            manager = HotKeyManager(backend: carbon)
            hotKeys = HotKeyConfigurator(store: store, manager: manager)
        }

        @MainActor
        func model(onClear: (() -> Void)? = nil) -> SettingsViewModel {
            SettingsViewModel(
                store: store, launchAtLoginService: login, permissionsService: MockPermissionsService(),
                hotKeys: hotKeys, onClearHistoryRequest: onClear ?? {}
            )
        }
    }

    @Test("A requested pane is used by the next model made, and only by that one")
    func requestBeforeModel() throws {
        let rig = try Rig()
        SettingsViewModel.request(.permissions)
        let first = rig.model()
        #expect(first.selectedTab == .permissions)
        withExtendedLifetime(first) {}
        #expect(rig.model().selectedTab == .general)
    }

    @Test("A requested pane reaches a live model at once and does not linger for a later one")
    func requestWithLiveModel() throws {
        let rig = try Rig()
        let live = rig.model()
        SettingsViewModel.request(.ports)
        #expect(live.selectedTab == .ports)
        #expect(rig.model().selectedTab == .general)
    }

    @Test("Launch at login turned on is saved")
    func launchAtLoginOn() throws {
        let rig = try Rig()
        let model = rig.model()
        model.setLaunchAtLogin(true)
        #expect(model.isLaunchAtLoginEnabled)
        #expect(rig.store.launchAtLoginEnabled)
        #expect(model.launchAtLoginError == nil)
    }

    @Test("A refusal from the system is shown and the switch goes back")
    func launchAtLoginRefused() throws {
        let rig = try Rig()
        let model = rig.model()
        let refusal = LaunchAtLoginError.registrationFailed("not allowed")
        rig.login.shouldThrowOnEnable = refusal
        model.setLaunchAtLogin(true)
        #expect(model.launchAtLoginError == refusal.localizedDescription)
        #expect(!model.isLaunchAtLoginEnabled)
        #expect(!rig.store.launchAtLoginEnabled)

        // Turning off refused: the item is still on, and so is the switch.
        rig.login.shouldThrowOnEnable = nil
        model.setLaunchAtLogin(true)
        #expect(model.launchAtLoginError == nil, "a success clears the old error")
        rig.login.shouldThrowOnDisable = .systemError("busy")
        model.setLaunchAtLogin(false)
        #expect(model.launchAtLoginError != nil)
        #expect(model.isLaunchAtLoginEnabled)
        #expect(rig.store.launchAtLoginEnabled)
    }

    @Test("Reset turns settings and the login item back, and leaves the history and other features' keys alone")
    func reset() throws {
        let rig = try Rig()
        var clearRequests = 0
        let model = rig.model(onClear: { clearRequests += 1 })
        rig.defaults.set(true, forKey: "zenith_clipboard_clear_on_lock")
        rig.defaults.set(["com.example.secret"], forKey: ClipboardPrivacySettings.Keys.ignoredApps)
        model.historyLimit = 99
        model.setSoundChoice(.muted, for: .capture)
        rig.store.soundEffectsEnabled = false
        model.setLaunchAtLogin(true)

        model.resetAllDefaults()

        #expect(model.historyLimit == SettingsStore.defaultHistoryLimit)
        #expect(rig.store.soundEffectsEnabled)
        #expect(rig.store.soundEffectAssignments == SoundChoice.defaultAssignments)
        #expect(!model.isLaunchAtLoginEnabled)
        #expect(!rig.store.launchAtLoginEnabled)
        #expect(clearRequests == 0, "resetting settings must not clear the clipboard history")
        #expect(rig.defaults.bool(forKey: "zenith_clipboard_clear_on_lock"))
        #expect(rig.defaults.stringArray(forKey: ClipboardPrivacySettings.Keys.ignoredApps) == ["com.example.secret"])
    }

    @Test("Clearing the history goes to whoever was given, once")
    func clearHistory() throws {
        let rig = try Rig()
        var clearRequests = 0
        let model = rig.model(onClear: { clearRequests += 1 })
        #expect(!model.showClearConfirmation)
        model.clearClipboardHistory()
        #expect(clearRequests == 1)
    }

    @Test("A shortcut already in use is refused with the reason, and the old one stays")
    func shortcutConflict() throws {
        let rig = try Rig()
        _ = rig.hotKeys.registerAll([(HotKeyDefinition.defaultClipboard, { @Sendable in }), (HotKeyDefinition.defaultAreaCapture, { @Sendable in })])
        let model = rig.model()
        let clipboard = HotKeyDefinition.defaultClipboard
        let taken = HotKeyDefinition(
            id: HotKeyDefinition.defaultAreaCapture.id, name: "Area", keyCode: clipboard.keyCode,
            carbonModifiers: clipboard.carbonModifiers, keyEquivalent: clipboard.keyEquivalent
        )

        #expect(!model.updateHotkey(taken))
        let message = try #require(model.shortcutConflictError)
        #expect(message.contains(clipboard.name))
        #expect(message.contains(clipboard.keyEquivalent))
        #expect(rig.manager.registeredHotKeys[taken.id] == HotKeyDefinition.defaultAreaCapture)
        #expect(rig.store.hotkey(for: taken.id)?.keyCode != clipboard.keyCode)
    }

    @Test("A shortcut the system refuses keeps the old one, and a later success clears the message")
    func shortcutUnavailable() throws {
        let rig = try Rig()
        _ = rig.hotKeys.registerAll([(HotKeyDefinition.defaultClipboard, { @Sendable in })])
        let model = rig.model()
        let old = HotKeyDefinition.defaultClipboard
        let other = HotKeyDefinition(
            id: old.id, name: old.name, keyCode: 40, carbonModifiers: old.carbonModifiers, keyEquivalent: "⌘⇧K"
        )
        rig.carbon.failingKeyCodes = [40]
        #expect(!model.updateHotkey(other))
        #expect(model.shortcutConflictError?.contains("⌘⇧K") == true)
        #expect(rig.manager.registeredHotKeys[old.id] == old)

        rig.carbon.failingKeyCodes = []
        #expect(model.updateHotkey(other))
        #expect(model.shortcutConflictError == nil)
        #expect(rig.store.hotkey(for: old.id) == other)
    }
}
