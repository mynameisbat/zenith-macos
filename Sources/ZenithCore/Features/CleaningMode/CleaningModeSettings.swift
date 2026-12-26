import Foundation
import Observation

/// How the screen looks while Cleaning Mode blocks input.
public enum CleaningModeAppearance: String, CaseIterable, Sendable, Identifiable {
    /// Every display goes black, so smudges show up best.
    case black
    /// The screen stays visible behind a dark veil, with a small indicator.
    case dimmed

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .black: return String(localized: "Black Screen")
        case .dimmed: return String(localized: "Dimmed")
        }
    }
}

/// The Cleaning Mode preferences: how long it lasts, how it looks, and whether its global shortcut is on.
@MainActor
@Observable
public final class CleaningModeSettings {
    public static let shared = CleaningModeSettings()

    public enum Keys {
        public static let duration = "zenith.cleaningMode.durationSeconds"
        public static let appearance = "zenith.cleaningMode.appearance"
        public static let hotKeyEnabled = "zenith.cleaningMode.hotKeyEnabled"
    }

    /// The shortest and longest time limit. Cleaning Mode always ends by itself, at the latest after five minutes.
    public static let minimumDuration = 15
    public static let maximumDuration = 300
    public static let defaultDuration = 60
    /// The choices offered in Settings.
    public static let durationChoices = [15, 30, 45, 60, 90, 120, 180, 300]

    private let defaults: UserDefaults
    private var storedDurationSeconds: Int
    private var storedAppearance: CleaningModeAppearance
    private var storedHotKeyEnabled: Bool

    public init(userDefaults: UserDefaults = .standard) {
        self.defaults = userDefaults
        let stored = userDefaults.object(forKey: Keys.duration) as? Int ?? Self.defaultDuration
        self.storedDurationSeconds = Self.clamp(stored)
        self.storedAppearance = userDefaults.string(forKey: Keys.appearance).flatMap(CleaningModeAppearance.init(rawValue:)) ?? .black
        self.storedHotKeyEnabled = userDefaults.bool(forKey: Keys.hotKeyEnabled)
    }

    /// How long input stays blocked, in seconds (15 to 300, default 60).
    public var durationSeconds: Int {
        get { storedDurationSeconds }
        set {
            storedDurationSeconds = Self.clamp(newValue)
            defaults.set(storedDurationSeconds, forKey: Keys.duration)
        }
    }

    public var appearance: CleaningModeAppearance {
        get { storedAppearance }
        set {
            storedAppearance = newValue
            defaults.set(newValue.rawValue, forKey: Keys.appearance)
        }
    }

    /// Whether the global shortcut that starts Cleaning Mode is registered. Off by default.
    public var hotKeyEnabled: Bool {
        get { storedHotKeyEnabled }
        set {
            storedHotKeyEnabled = newValue
            defaults.set(newValue, forKey: Keys.hotKeyEnabled)
        }
    }

    public static func clamp(_ seconds: Int) -> Int {
        min(max(seconds, minimumDuration), maximumDuration)
    }

    /// A duration in words, as the system's locale writes it ("1 minute, 30 seconds").
    public nonisolated static func durationText(_ seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 60 ? [.minute, .second] : [.second]
        formatter.unitsStyle = .full
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: TimeInterval(seconds)) ?? "\(seconds)"
    }

    /// A duration as a clock shows it ("1:05").
    public nonisolated static func countdownText(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}
