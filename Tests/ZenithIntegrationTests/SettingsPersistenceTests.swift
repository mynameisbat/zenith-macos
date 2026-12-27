import Foundation
import Testing
@testable import ZenithCore
import ZenithTestSupport

/// What one run of Zenith saves, the next one reads.
@Suite("SettingsPersistenceTests")
struct SettingsPersistenceTests {
    private let name = "settings-persistence.\(UUID().uuidString)"

    private func defaults() throws -> UserDefaults {
        try #require(TestDefaults.make(name))
    }

    @Test("Every setting is read back by a second store on the same suite")
    func roundTrip() throws {
        let first = SettingsStore(userDefaults: try defaults())
        let hotkey = HotKeyDefinition(
            id: HotKeyDefinition.defaultClipboard.id, name: "Clipboard", keyCode: 40,
            carbonModifiers: CarbonModifierFlags([.control, .option]).rawValue, keyEquivalent: "⌃⌥K"
        )
        var assignments = SoundChoice.defaultAssignments
        assignments[SoundEffect.capture.rawValue] = .custom(relativePath: "click.wav", displayName: "click")
        first.historyLimit = 42
        first.soundEffectsEnabled = false
        first.soundVolume = 0.3
        first.launchAtLoginEnabled = true
        first.updateHotkey(hotkey)
        first.soundEffectAssignments = assignments
        first.dohProvider = .quad9

        let second = SettingsStore(userDefaults: try defaults())
        #expect(second.historyLimit == 42)
        #expect(!second.soundEffectsEnabled)
        #expect(second.soundVolume == 0.3)
        #expect(second.launchAtLoginEnabled)
        #expect(second.hotkey(for: hotkey.id) == hotkey)
        #expect(second.soundEffectAssignments == assignments)
        #expect(second.dohProvider == .quad9)
    }

    @Test("A damaged value falls back to its default, and only that value")
    func damaged() throws {
        let defaults = try defaults()
        defaults.set("plenty", forKey: SettingsStore.Keys.historyLimit)
        defaults.set("maybe", forKey: SettingsStore.Keys.soundEffectsEnabled)
        defaults.set("loud", forKey: SettingsStore.Keys.soundVolume)
        defaults.set(Data("junk".utf8), forKey: SettingsStore.Keys.hotkeyMappings)
        defaults.set(Data("junk".utf8), forKey: SettingsStore.Keys.soundEffectAssignments)
        defaults.set(Data("junk".utf8), forKey: SettingsStore.Keys.dohProvider)

        let store = SettingsStore(userDefaults: defaults)
        #expect(store.historyLimit == SettingsStore.defaultHistoryLimit)
        #expect(store.soundEffectsEnabled == SettingsStore.defaultSoundEffectsEnabled)
        #expect(store.soundVolume == SettingsStore.defaultSoundVolume)
        #expect(store.hotkeyMappings == HotKeyDefinition.defaultDictionary)
        #expect(store.soundEffectAssignments == SoundChoice.defaultAssignments)
        #expect(store.dohProvider == .cloudflare)

        store.historyLimit = 100_000
        #expect(SettingsStore(userDefaults: defaults).historyLimit == SettingsStore.maxHistoryLimit)
    }
}
