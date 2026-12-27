import Foundation
import Observation
import Synchronization
import ZenithFoundation

/// High-performance, thread-safe user configuration store backed by UserDefaults.
/// `@Observable` but not main-actor: any thread may write. A write is stored at once and announced on the main
/// thread; SwiftUI views just read the properties, code that must follow every change uses `addChangeHandler`.
@Observable
public final class SettingsStore: Sendable {
    public static let shared = SettingsStore()

    // SAFETY: UserDefaults is documented as thread-safe; the SDK does not mark it Sendable.
    @ObservationIgnored private nonisolated(unsafe) let userDefaults: UserDefaults
    @ObservationIgnored private let errorReporter: any ErrorReporting
    @ObservationIgnored private let values: Mutex<Values>
    @ObservationIgnored private let changeHandlers = Mutex<[UUID: @Sendable () -> Void]>([:])

    // MARK: - UserDefaults Keys
    public enum Keys {
        public static let historyLimit = "gg_history_limit"
        public static let soundEffectsEnabled = "gg_sound_effects_enabled"
        public static let soundVolume = "gg_sound_volume"
        public static let launchAtLoginEnabled = "gg_launch_at_login_enabled"
        public static let hotkeyMappings = "gg_hotkey_mappings"
        public static let soundEffectAssignments = "gg_sound_effect_assignments"
        public static let dohProvider = "gg_doh_provider"
    }

    // MARK: - Constants & Defaults
    public static let minHistoryLimit: Int = 5
    public static let maxHistoryLimit: Int = 500
    public static let defaultHistoryLimit: Int = 20
    public static let defaultSoundEffectsEnabled: Bool = true
    public static let defaultSoundVolume: Float = 0.8
    public static let defaultLaunchAtLoginEnabled: Bool = false

    // MARK: - Backing Storage (Protected by the Mutex)
    private struct Values {
        var historyLimit: Int
        var soundEffectsEnabled: Bool
        var soundVolume: Float
        var launchAtLoginEnabled: Bool
        var hotkeyMappings: [String: HotKeyDefinition]
        var soundEffectAssignments: [String: SoundChoice]
        var dohProvider: DoHProvider
    }

    // MARK: - Observable Properties

    /// Maximum number of clipboard history items retained before FIFO eviction.
    /// Strictly clamped to the range [5, 500]. Defaults to 20.
    public var historyLimit: Int {
        get {
            access(keyPath: \.historyLimit)
            return values.withLock { $0.historyLimit }
        }
        set {
            let clamped = min(max(newValue, Self.minHistoryLimit), Self.maxHistoryLimit)
            values.withLock {
                $0.historyLimit = clamped
                userDefaults.set(clamped, forKey: Keys.historyLimit)
            }
            announce { $0.withMutation(keyPath: \.historyLimit) {} }
        }
    }

    /// Whether sound effects (copy pop, paste sound, shutter click) are played.
    /// Defaults to true.
    public var soundEffectsEnabled: Bool {
        get {
            access(keyPath: \.soundEffectsEnabled)
            return values.withLock { $0.soundEffectsEnabled }
        }
        set {
            values.withLock {
                $0.soundEffectsEnabled = newValue
                userDefaults.set(newValue, forKey: Keys.soundEffectsEnabled)
            }
            announce { $0.withMutation(keyPath: \.soundEffectsEnabled) {} }
        }
    }

    /// Master volume level for audio feedback [0.0, 1.0]. Defaults to 0.8.
    public var soundVolume: Float {
        get {
            access(keyPath: \.soundVolume)
            return values.withLock { $0.soundVolume }
        }
        set {
            let clamped = min(max(newValue, 0.0), 1.0)
            values.withLock {
                $0.soundVolume = clamped
                userDefaults.set(clamped, forKey: Keys.soundVolume)
            }
            announce { $0.withMutation(keyPath: \.soundVolume) {} }
        }
    }

    /// Whether Zenith registers with SMAppService to launch on system login.
    /// Defaults to false.
    public var launchAtLoginEnabled: Bool {
        get {
            access(keyPath: \.launchAtLoginEnabled)
            return values.withLock { $0.launchAtLoginEnabled }
        }
        set {
            values.withLock {
                $0.launchAtLoginEnabled = newValue
                userDefaults.set(newValue, forKey: Keys.launchAtLoginEnabled)
            }
            announce { $0.withMutation(keyPath: \.launchAtLoginEnabled) {} }
        }
    }

    /// Semantic alias for launchAtLoginEnabled.
    public var launchAtLogin: Bool {
        get { launchAtLoginEnabled }
        set { launchAtLoginEnabled = newValue }
    }

    /// Dictionary mapping shortcut action IDs to their configured HotKeyDefinition.
    public var hotkeyMappings: [String: HotKeyDefinition] {
        get {
            access(keyPath: \.hotkeyMappings)
            return values.withLock { $0.hotkeyMappings }
        }
        set {
            let failure: (any Error)? = values.withLock {
                $0.hotkeyMappings = newValue
                return Self.saveHotkeys(newValue, to: userDefaults)
            }
            report(failure, operation: "Saving the shortcuts")
            announce { $0.withMutation(keyPath: \.hotkeyMappings) {} }
        }
    }

    /// Dictionary mapping semantic sound effect actions to their configured SoundChoice.
    public var soundEffectAssignments: [String: SoundChoice] {
        get {
            access(keyPath: \.soundEffectAssignments)
            return values.withLock { $0.soundEffectAssignments }
        }
        set {
            let failure: (any Error)? = values.withLock {
                $0.soundEffectAssignments = newValue
                return Self.saveSoundAssignments(newValue, to: userDefaults)
            }
            report(failure, operation: "Saving the sound choices")
            announce { $0.withMutation(keyPath: \.soundEffectAssignments) {} }
        }
    }

    /// DNS-over-HTTPS encrypted provider preference.
    public var dohProvider: DoHProvider {
        get {
            access(keyPath: \.dohProvider)
            return values.withLock { $0.dohProvider }
        }
        set {
            let failure: (any Error)? = values.withLock {
                $0.dohProvider = newValue
                return Self.saveDoHProvider(newValue, to: userDefaults)
            }
            report(failure, operation: "Saving the DNS provider")
            announce { $0.withMutation(keyPath: \.dohProvider) {} }
        }
    }

    // MARK: - Initializer

    /// Initializes a SettingsStore instance with a target UserDefaults container.
    /// - Parameter userDefaults: Backing UserDefaults instance (defaults to `.standard`).
    public convenience init(userDefaults: UserDefaults = .standard) {
        self.init(userDefaults: userDefaults, errorReporter: ErrorReporter.shared)
    }

    package init(userDefaults: UserDefaults, errorReporter: any ErrorReporting) {
        self.userDefaults = userDefaults
        self.errorReporter = errorReporter

        // 1. History limit with boundary clamping
        let storedLimit = userDefaults.object(forKey: Keys.historyLimit) as? Int ?? Self.defaultHistoryLimit
        let historyLimit = min(max(storedLimit, Self.minHistoryLimit), Self.maxHistoryLimit)

        // 2. Sound effects with explicit true default fallback
        let soundEffectsEnabled: Bool
        if let storedSound = userDefaults.object(forKey: Keys.soundEffectsEnabled) as? Bool {
            soundEffectsEnabled = storedSound
        } else {
            soundEffectsEnabled = Self.defaultSoundEffectsEnabled
        }

        // 2b. Sound volume level
        let soundVolume: Float
        if let storedVolume = userDefaults.object(forKey: Keys.soundVolume) as? Float {
            soundVolume = min(max(storedVolume, 0.0), 1.0)
        } else if let storedDouble = userDefaults.object(forKey: Keys.soundVolume) as? Double {
            soundVolume = min(max(Float(storedDouble), 0.0), 1.0)
        } else {
            soundVolume = Self.defaultSoundVolume
        }

        // 3. Launch at login
        let launchAtLoginEnabled = userDefaults.bool(forKey: Keys.launchAtLoginEnabled)

        // 4. Hotkey mappings with preset fallback
        let hotkeyMappings = Self.loadHotkeys(from: userDefaults, reporter: errorReporter)

        // 5. Sound effect assignments
        let soundEffectAssignments = Self.loadSoundAssignments(from: userDefaults, reporter: errorReporter)

        // 6. DoH Provider
        let dohProvider = Self.loadDoHProvider(from: userDefaults, reporter: errorReporter)

        self.values = Mutex(Values(
            historyLimit: historyLimit,
            soundEffectsEnabled: soundEffectsEnabled,
            soundVolume: soundVolume,
            launchAtLoginEnabled: launchAtLoginEnabled,
            hotkeyMappings: hotkeyMappings,
            soundEffectAssignments: soundEffectAssignments,
            dohProvider: dohProvider
        ))
    }

    // MARK: - Public Management Operations

    /// Resets all preferences back to out-of-the-box defaults and clears persisted overrides.
    public func resetToDefaults() {
        values.withLock {
            $0 = Values(
                historyLimit: Self.defaultHistoryLimit,
                soundEffectsEnabled: Self.defaultSoundEffectsEnabled,
                soundVolume: Self.defaultSoundVolume,
                launchAtLoginEnabled: Self.defaultLaunchAtLoginEnabled,
                hotkeyMappings: HotKeyDefinition.defaultDictionary,
                soundEffectAssignments: SoundChoice.defaultAssignments,
                dohProvider: .cloudflare
            )

            userDefaults.removeObject(forKey: Keys.historyLimit)
            userDefaults.removeObject(forKey: Keys.soundEffectsEnabled)
            userDefaults.removeObject(forKey: Keys.soundVolume)
            userDefaults.removeObject(forKey: Keys.launchAtLoginEnabled)
            userDefaults.removeObject(forKey: Keys.hotkeyMappings)
            userDefaults.removeObject(forKey: Keys.soundEffectAssignments)
            userDefaults.removeObject(forKey: Keys.dohProvider)
        }

        announce {
            $0.withMutation(keyPath: \.historyLimit) {}
            $0.withMutation(keyPath: \.soundEffectsEnabled) {}
            $0.withMutation(keyPath: \.soundVolume) {}
            $0.withMutation(keyPath: \.launchAtLoginEnabled) {}
            $0.withMutation(keyPath: \.hotkeyMappings) {}
            $0.withMutation(keyPath: \.soundEffectAssignments) {}
            $0.withMutation(keyPath: \.dohProvider) {}
        }
    }

    /// Calls `handler` on the main thread after every change, at once for a write made there. For code that must have
    /// acted before the writer goes on, which observation (a later main-actor job) does not promise.
    @discardableResult
    package func addChangeHandler(_ handler: @escaping @Sendable () -> Void) -> UUID {
        let id = UUID()
        changeHandlers.withLock { $0[id] = handler }
        return id
    }

    package func removeChangeHandler(_ id: UUID) {
        changeHandlers.withLock { $0[id] = nil }
    }

    /// Updates or replaces the definition for a specific shortcut action.
    /// - Parameter definition: The new hotkey definition.
    public func updateHotkey(_ definition: HotKeyDefinition) {
        var current = hotkeyMappings
        current[definition.id] = definition
        self.hotkeyMappings = current
    }

    /// Retrieves the hotkey definition configured for a given action ID.
    /// - Parameter id: Unique action identifier (e.g. "clipboard.toggle").
    /// - Returns: The registered HotKeyDefinition, or nil if none exists.
    public func hotkey(for id: String) -> HotKeyDefinition? {
        hotkeyMappings[id]
    }

    /// The shortcut an action really has: the one saved in Settings, or its built-in one.
    public func effectiveHotkey(for id: String) -> HotKeyDefinition? {
        hotkey(for: id) ?? HotKeyDefinition.builtIn(for: id)
    }

    /// Atomic value snapshot of the current settings.
    public var state: SettingsState {
        get {
            access(keyPath: \.historyLimit)
            access(keyPath: \.soundEffectsEnabled)
            access(keyPath: \.launchAtLoginEnabled)
            access(keyPath: \.hotkeyMappings)
            access(keyPath: \.soundVolume)
            access(keyPath: \.soundEffectAssignments)
            return values.withLock {
                SettingsState(
                    historyLimit: $0.historyLimit,
                    soundEffectsEnabled: $0.soundEffectsEnabled,
                    launchAtLoginEnabled: $0.launchAtLoginEnabled,
                    hotkeyMappings: $0.hotkeyMappings,
                    soundVolume: $0.soundVolume,
                    soundEffectAssignments: $0.soundEffectAssignments
                )
            }
        }
        set {
            historyLimit = newValue.historyLimit
            soundEffectsEnabled = newValue.soundEffectsEnabled
            launchAtLoginEnabled = newValue.launchAtLoginEnabled
            hotkeyMappings = newValue.hotkeyMappings
            soundVolume = newValue.soundVolume
            soundEffectAssignments = newValue.soundEffectAssignments
        }
    }

    // MARK: - Private Helpers

    /// At once on the main thread, else on its next turn; the value is already stored either way.
    private func announce(_ change: @escaping @Sendable (SettingsStore) -> Void) {
        if Thread.isMainThread {
            change(self)
            runChangeHandlers()
        } else {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                change(self)
                self.runChangeHandlers()
            }
        }
    }

    private func runChangeHandlers() {
        for handler in changeHandlers.withLock({ Array($0.values) }) {
            handler()
        }
    }

    private func report(_ error: (any Error)?, operation: String) {
        guard let error else { return }
        errorReporter.report(error, operation: operation, category: .settings, presentation: .logOnly)
    }

    private static func loadHotkeys(from defaults: UserDefaults, reporter: any ErrorReporting) -> [String: HotKeyDefinition] {
        guard let data = defaults.data(forKey: Keys.hotkeyMappings) else { return HotKeyDefinition.defaultDictionary }
        do {
            return try JSONDecoder().decode([String: HotKeyDefinition].self, from: data)
        } catch {
            reporter.report(error, operation: "Reading the saved shortcuts", category: .settings, presentation: .logOnly)
            return HotKeyDefinition.defaultDictionary
        }
    }

    private static func saveHotkeys(_ mappings: [String: HotKeyDefinition], to defaults: UserDefaults) -> (any Error)? {
        save(mappings, forKey: Keys.hotkeyMappings, to: defaults)
    }

    private static func loadSoundAssignments(from defaults: UserDefaults, reporter: any ErrorReporting) -> [String: SoundChoice] {
        guard let data = defaults.data(forKey: Keys.soundEffectAssignments) else { return SoundChoice.defaultAssignments }
        do {
            return try JSONDecoder().decode([String: SoundChoice].self, from: data)
        } catch {
            reporter.report(error, operation: "Reading the saved sound choices", category: .settings, presentation: .logOnly)
            return SoundChoice.defaultAssignments
        }
    }

    private static func saveSoundAssignments(_ assignments: [String: SoundChoice], to defaults: UserDefaults) -> (any Error)? {
        save(assignments, forKey: Keys.soundEffectAssignments, to: defaults)
    }

    private static func loadDoHProvider(from defaults: UserDefaults, reporter: any ErrorReporting) -> DoHProvider {
        if let data = defaults.data(forKey: Keys.dohProvider) {
            do {
                return try JSONDecoder().decode(DoHProvider.self, from: data)
            } catch {
                reporter.report(error, operation: "Reading the saved DNS provider", category: .settings, presentation: .logOnly)
            }
        }
        if let str = defaults.string(forKey: Keys.dohProvider) {
            switch str.lowercased() {
            case "cloudflare": return .cloudflare
            case "adguard": return .adguard
            case "google": return .google
            case "quad9": return .quad9
            default: break
            }
        }
        return .cloudflare
    }

    private static func saveDoHProvider(_ provider: DoHProvider, to defaults: UserDefaults) -> (any Error)? {
        save(provider, forKey: Keys.dohProvider, to: defaults)
    }

    /// Returns what went wrong, for the caller to report once it has left the Mutex.
    private static func save(_ value: some Encodable, forKey key: String, to defaults: UserDefaults) -> (any Error)? {
        do {
            defaults.set(try JSONEncoder().encode(value), forKey: key)
            return nil
        } catch {
            return error
        }
    }
}
