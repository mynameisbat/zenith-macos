import Foundation

// White balance of an external monitor over DDC: its RGB gains (VCP 0x16, 0x18, 0x1A) and colour preset (0x14).
//
// Nothing can measure the light a monitor gives off (no sensor; a screenshot holds the same pixels on every display,
// and a phone camera has its own white balance and sees a MacBook's narrow red phosphor differently from an eye), so
// matching is done by the user's eye: the same patch on both displays, and a question at a time ("warmer or cooler?")
// that `WhiteBalanceSearch` halves its way through. On the monitor this was tried on (an LG over HDMI) the match was
// far from the factory value (50/50/50 to about 37/33/63), much further than "a few steps", hence a search over the
// whole range rather than small nudges.

/// One of the three gain channels.
public enum WhiteBalanceChannel: CaseIterable, Sendable {
    case red, green, blue

    public var code: UInt8 {
        switch self {
        case .red: return VCPCode.redGain
        case .green: return VCPCode.greenGain
        case .blue: return VCPCode.blueGain
        }
    }
}

/// A monitor's red, green and blue gain, in its own units (0...`maximum`, usually 100; 50 is the usual factory value).
public struct WhiteBalanceGains: Equatable, Sendable, Codable {
    public var red: UInt16
    public var green: UInt16
    public var blue: UInt16

    public init(red: UInt16, green: UInt16, blue: UInt16) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public subscript(channel: WhiteBalanceChannel) -> UInt16 {
        get {
            switch channel {
            case .red: return red
            case .green: return green
            case .blue: return blue
            }
        }
        set {
            switch channel {
            case .red: red = newValue
            case .green: green = newValue
            case .blue: blue = newValue
            }
        }
    }

    /// Each value no higher than `maximum`.
    public func clamped(to maximum: UInt16) -> WhiteBalanceGains {
        WhiteBalanceGains(red: min(red, maximum), green: min(green, maximum), blue: min(blue, maximum))
    }
}

/// A monitor's colour preset and gains: what a session starts from and what "Restore Original" puts back.
public struct WhiteBalanceState: Equatable, Sendable, Codable {
    /// VCP 0x14, `nil` when the monitor did not answer it.
    public var preset: UInt8?
    /// `nil` when the monitor did not answer them, or was only seen in a factory preset: only its preset is then put
    /// back. A factory preset's own gains do not belong here. Given a gain in a factory preset, most monitors go to
    /// their User mode and keep it there, in place of the user's own.
    public var gains: WhiteBalanceGains?
    /// The User mode `gains` belong to, and have to be written in. `nil` for a monitor that does not report its preset,
    /// and in what an earlier version saved from a factory preset.
    public var gainsPreset: UInt8?

    /// Gains read while the monitor was in a User mode belong to that mode.
    public init(preset: UInt8?, gains: WhiteBalanceGains?, gainsPreset: UInt8? = nil) {
        self.preset = preset
        self.gains = gains
        self.gainsPreset = gains == nil ? nil : gainsPreset ?? preset.flatMap { DisplayColorPreset.isUser($0) ? $0 : nil }
    }
}

/// The values of "Select Color Preset" (VCP 0x14 in VESA MCCS).
public enum DisplayColorPreset {
    public static let sRGB: UInt8 = 0x01
    public static let native: UInt8 = 0x02
    public static let kelvin6500: UInt8 = 0x05
    public static let user1: UInt8 = 0x0B

    /// The preset's name ("6500 K", "User 1"). Kelvin values and "sRGB" read the same in every language.
    public static func name(for code: UInt8) -> String {
        switch code {
        case 0x01: return "sRGB"
        case 0x02: return String(localized: "Native")
        case 0x03: return "4000 K"
        case 0x04: return "5000 K"
        case 0x05: return "6500 K"
        case 0x06: return "7500 K"
        case 0x07: return "8200 K"
        case 0x08: return "9300 K"
        case 0x09: return "10000 K"
        case 0x0A: return "11500 K"
        case 0x0B: return String(localized: "User 1")
        case 0x0C: return String(localized: "User 2")
        case 0x0D: return String(localized: "User 3")
        default:
            let hex = String(format: "0x%02X", code)
            return String(localized: "Preset \(hex)")
        }
    }

    /// Whether the preset is one of the User modes, the only ones in which the gains apply.
    public static func isUser(_ code: UInt8) -> Bool { (0x0B...0x0D).contains(code) }

    /// The presets a monitor lists in its capabilities (`14(01 05 08 0B)`), or `nil`.
    public static func parseCapabilities(_ capabilities: String) -> [UInt8]? {
        DDCCapabilities.values(of: VCPCode.colorPreset, in: capabilities)
    }

    /// The factory presets meant to have the white of a Mac's display (D65), best first: 6500 K, then sRGB. Only the
    /// ones the monitor lists; both when it lists nothing (most monitors have them).
    public static func referencePresets(listed: [UInt8]?) -> [UInt8] {
        let wanted = [kelvin6500, sRGB]
        guard let listed else { return wanted }
        return wanted.filter(listed.contains)
    }

    /// The User mode a session switches to before changing the gains: the first one the monitor lists, else User 1.
    public static func userPreset(listed: [UInt8]?) -> UInt8 {
        listed?.first(where: isUser) ?? user1
    }
}

/// Where a match is on two axes, each -1...1 around the gains a search started from.
public struct WhiteBalanceAdjustment: Equatable, Sendable {
    /// Positive is cooler (less red and green, more blue), negative warmer (less blue).
    public var temperature: Double
    /// Positive is more magenta (less green), negative greener (less red and blue).
    public var tint: Double

    public init(temperature: Double = 0, tint: Double = 0) {
        self.temperature = temperature
        self.tint = tint
    }

    /// How far each axis reaches at ±1, as a share of the gains' maximum. Cooling takes red and green down and blue up
    /// together, so the white does not lose much brightness; nothing else raises a gain, so the bright end clips less.
    static let coolCut = 0.25
    static let coolBoost = 0.30
    static let warmCut = 0.30
    static let magentaCut = 0.10
    static let greenCut = 0.08

    /// The gains this adjustment gives, starting from `base`, within 0...`maximum`.
    public func gains(from base: WhiteBalanceGains, maximum: UInt16) -> WhiteBalanceGains {
        let scale = Double(maximum)
        var red = Double(base.red)
        var green = Double(base.green)
        var blue = Double(base.blue)
        let t = min(max(temperature, -1), 1)
        let m = min(max(tint, -1), 1)
        if t >= 0 {
            red -= Self.coolCut * t * scale
            green -= Self.coolCut * t * scale
            blue += Self.coolBoost * t * scale
        } else {
            blue -= Self.warmCut * -t * scale
        }
        if m >= 0 {
            green -= Self.magentaCut * m * scale
        } else {
            red -= Self.greenCut * -m * scale
            blue -= Self.greenCut * -m * scale
        }
        func value(_ x: Double) -> UInt16 { UInt16(min(max(x.rounded(), 0), scale)) }
        return WhiteBalanceGains(red: value(red), green: value(green), blue: value(blue))
    }
}

/// Finds the white that matches by halving: the user says how the external display looks next to the built-in one,
/// and each answer keeps the half of the range that can still match. Temperature first (warmer / cooler), then tint
/// (greener / pinker); "the same" ends a stage early, and a stage also ends by itself once the range is too narrow to
/// change a gain by more than a step or two (`stepsPerStage` answers).
public struct WhiteBalanceSearch: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        case temperature, tint, done
    }

    /// How the external display looks next to the built-in one.
    public enum Answer: Equatable, Sendable {
        /// More yellow or orange: it needs to be cooler.
        case warmer
        /// More blue: it needs to be warmer.
        case cooler
        /// Greener: it needs more magenta.
        case greener
        /// Pinker or more purple: it needs more green.
        case pinker
        case same
    }

    /// Answers per stage before it ends by itself: the range is then 1/16 of its width, under two gain steps.
    public static let stepsPerStage = 5

    private struct Point: Equatable, Sendable {
        var stage: Stage
        var adjustment: WhiteBalanceAdjustment
        var low: Double
        var high: Double
        var answered: Int
    }

    private var point = Point(stage: .temperature, adjustment: WhiteBalanceAdjustment(), low: -1, high: 1, answered: 0)
    private var history: [Point] = []

    public init() {}

    public var stage: Stage { point.stage }
    public var adjustment: WhiteBalanceAdjustment { point.adjustment }
    /// Answers given in the current stage.
    public var answeredInStage: Int { point.answered }
    /// Whether `undo()` has anything to take back.
    public var canUndo: Bool { !history.isEmpty }
    /// Whether anything has been answered at all.
    public var hasStarted: Bool { !history.isEmpty }

    /// Moves on from `answer`; an answer that does not belong to the current stage changes nothing.
    public mutating func answer(_ answer: Answer) {
        let before = point
        switch (point.stage, answer) {
        case (.temperature, .warmer), (.tint, .greener):
            // Needs to go up the axis (cooler, more magenta).
            point.low = current
            narrow()
        case (.temperature, .cooler), (.tint, .pinker):
            point.high = current
            narrow()
        case (.temperature, .same), (.tint, .same):
            nextStage()
        default:
            return
        }
        history.append(before)
    }

    /// Takes the last answer back.
    public mutating func undo() {
        guard let last = history.popLast() else { return }
        point = last
    }

    private var current: Double {
        point.stage == .tint ? point.adjustment.tint : point.adjustment.temperature
    }

    private mutating func narrow() {
        let middle = (point.low + point.high) / 2
        if point.stage == .tint { point.adjustment.tint = middle } else { point.adjustment.temperature = middle }
        point.answered += 1
        if point.answered >= Self.stepsPerStage { nextStage() }
    }

    private mutating func nextStage() {
        point.stage = point.stage == .temperature ? .tint : .done
        point.low = -1
        point.high = 1
        point.answered = 0
    }
}
