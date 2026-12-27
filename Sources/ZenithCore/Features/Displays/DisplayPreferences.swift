import Foundation
import Synchronization

/// What Zenith remembers about the displays between launches.
///
/// Only what nothing else remembers: a monitor keeps the brightness it was given over DDC, and macOS keeps the
/// built-in display's, but software dimming (a gamma table) ends with the process, and the virtual display exists only
/// while Zenith runs. Software dimming is kept per physical display (`DisplayDescriptor.key`), so it comes back when that
/// monitor is plugged in again, whatever `CGDirectDisplayID` it gets then.
public final class DisplayPreferences: Sendable {
    public static let shared = DisplayPreferences(defaults: .standard)

    static let gammaKey = "zenith_display_gamma_brightness"
    static let virtualEnabledKey = "zenith_virtual_display_enabled"
    static let virtualResolutionKey = "zenith_virtual_display_resolution"
    static let virtualTargetKey = "zenith_virtual_display_target"
    static let syncEnabledKey = "zenith_display_brightness_sync"
    static let syncCurvesKey = "zenith_display_sync_curves"
    static let whiteBalanceOriginalsKey = "zenith_display_white_balance_originals"

    // SAFETY: UserDefaults is documented as thread-safe; the SDK does not mark it Sendable.
    private nonisolated(unsafe) let defaults: UserDefaults?
    /// Without `defaults`: each value as property-list data, so that it can cross threads.
    private let memory = Mutex<[String: Data]>([:])

    /// `nil` keeps everything in memory (the screenshot renderer).
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    // MARK: Software dimming

    /// The software brightness last set on the display with this key, 0...1, or `nil` when it was left undimmed.
    public func gammaBrightness(forDisplayKey key: String) -> Double? {
        gammaValues[key]
    }

    /// Whether any display has a software brightness to put back.
    public var hasGammaBrightness: Bool { !gammaValues.isEmpty }

    /// Remembers the software brightness of a display; full brightness forgets it.
    public func setGammaBrightness(_ value: Double, forDisplayKey key: String) {
        var values = gammaValues
        if value >= 0.999 {
            guard values.removeValue(forKey: key) != nil else { return }
        } else {
            let clamped = min(max(value, 0), 1)
            guard values[key] != clamped else { return }
            values[key] = clamped
        }
        write(values.isEmpty ? nil : values, forKey: Self.gammaKey)
    }

    private var gammaValues: [String: Double] {
        (read(Self.gammaKey) as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
    }

    // MARK: Following the built-in display

    /// External displays follow the built-in display's brightness (off by default).
    public var brightnessSyncEnabled: Bool {
        get { (read(Self.syncEnabledKey) as? NSNumber)?.boolValue ?? false }
        set { write(newValue ? true : nil, forKey: Self.syncEnabledKey) }
    }

    /// What the user taught for the display with this key; a straight line when nothing was.
    public func syncCurve(forDisplayKey key: String) -> BrightnessSyncCurve {
        BrightnessSyncCurve(storedValue: syncCurves[key])
    }

    public func setSyncCurve(_ curve: BrightnessSyncCurve, forDisplayKey key: String) {
        var curves = syncCurves
        if curve.isLearned { curves[key] = curve.storedValue } else { curves.removeValue(forKey: key) }
        write(curves.isEmpty ? nil : curves, forKey: Self.syncCurvesKey)
    }

    private var syncCurves: [String: Any] {
        read(Self.syncCurvesKey) as? [String: Any] ?? [:]
    }

    // MARK: White balance

    /// The colour preset and gains the display with this key had before Zenith first changed them (Match White), or
    /// `nil` when Zenith never did or they were put back.
    public func whiteBalanceOriginal(forDisplayKey key: String) -> WhiteBalanceState? {
        guard let stored = whiteBalanceOriginals[key] as? [String: Any] else { return nil }
        func number(_ name: String) -> Int? { (stored[name] as? NSNumber)?.intValue }
        let preset = number("preset").flatMap { UInt8(exactly: $0) }
        var gains: WhiteBalanceGains?
        if let red = number("red").flatMap({ UInt16(exactly: $0) }),
           let green = number("green").flatMap({ UInt16(exactly: $0) }),
           let blue = number("blue").flatMap({ UInt16(exactly: $0) }) {
            gains = WhiteBalanceGains(red: red, green: green, blue: blue)
        }
        guard preset != nil || gains != nil else { return nil }
        return WhiteBalanceState(preset: preset, gains: gains, gainsPreset: number("gainsPreset").flatMap { UInt8(exactly: $0) })
    }

    public func setWhiteBalanceOriginal(_ state: WhiteBalanceState?, forDisplayKey key: String) {
        var originals = whiteBalanceOriginals
        if let state {
            var stored: [String: Int] = [:]
            if let preset = state.preset { stored["preset"] = Int(preset) }
            if let gains = state.gains {
                stored["red"] = Int(gains.red)
                stored["green"] = Int(gains.green)
                stored["blue"] = Int(gains.blue)
            }
            if let mode = state.gainsPreset { stored["gainsPreset"] = Int(mode) }
            originals[key] = stored
        } else {
            guard originals.removeValue(forKey: key) != nil else { return }
        }
        write(originals.isEmpty ? nil : originals, forKey: Self.whiteBalanceOriginalsKey)
    }

    private var whiteBalanceOriginals: [String: Any] {
        read(Self.whiteBalanceOriginalsKey) as? [String: Any] ?? [:]
    }

    // MARK: Virtual display

    /// The virtual display was on when Zenith last ran (turned off by the user, not by quitting).
    public var virtualDisplayEnabled: Bool {
        get { (read(Self.virtualEnabledKey) as? NSNumber)?.boolValue ?? false }
        set { write(newValue ? true : nil, forKey: Self.virtualEnabledKey) }
    }

    public var virtualDisplayResolution: VirtualDisplayResolution {
        get { (read(Self.virtualResolutionKey) as? String).flatMap(VirtualDisplayResolution.init(storageKey:)) ?? .fourK }
        set { write(newValue == .fourK ? nil : newValue.storageKey, forKey: Self.virtualResolutionKey) }
    }

    /// The external display the virtual display is shown on (`DisplayDescriptor.key`).
    public var virtualDisplayTargetKey: String? {
        get { read(Self.virtualTargetKey) as? String }
        set { write(newValue, forKey: Self.virtualTargetKey) }
    }

    // MARK: Storage

    private func read(_ key: String) -> Any? {
        if let defaults { return defaults.object(forKey: key) }
        guard let data = memory.withLock({ $0[key] }) else { return nil }
        // Encoded by `write` just before: it decodes.
        return try? PropertyListSerialization.propertyList(from: data, format: nil)
    }

    private func write(_ value: Any?, forKey key: String) {
        if let defaults {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            return
        }
        // Every value written here is a property list, as `UserDefaults` requires too.
        let data = value.flatMap { try? PropertyListSerialization.data(fromPropertyList: $0, format: .binary, options: 0) }
        memory.withLock { $0[key] = data }
    }
}

extension VirtualDisplayResolution {
    /// What is saved: not the raw value, which is the English label and may be reworded.
    var storageKey: String {
        switch self {
        case .fourK: return "4k"
        case .fiveK: return "5k"
        case .twoK: return "2k"
        }
    }

    init?(storageKey: String) {
        guard let match = Self.allCases.first(where: { $0.storageKey == storageKey }) else { return nil }
        self = match
    }
}
