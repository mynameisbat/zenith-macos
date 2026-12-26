import Foundation

/// A monitor's input (the "Input Select" feature, VCP 0x60 in VESA MCCS): which cable's picture it shows.
///
/// The values are MCCS's own (0x0F is DisplayPort 1, 0x11 HDMI 1 …); 0x1B is not in the standard but is what most
/// monitors with a USB-C input use for it. A monitor says which inputs it has in its capabilities string
/// (`vcp(… 60(0F 11 12) …)`); one that does not gets `common`.
public enum DisplayInputSource {
    /// The inputs offered when the monitor does not list its own, in the order a menu shows them.
    public static let common: [UInt8] = [0x0F, 0x10, 0x11, 0x12, 0x1B, 0x03, 0x04, 0x01, 0x02]

    /// The input's name, as a menu shows it ("HDMI 1"); a value MCCS does not name reads "Input 0x31". Connector names
    /// (HDMI, DisplayPort, USB-C …) are the same in every language and are not translated.
    public static func name(for code: UInt8) -> String {
        switch code {
        case 0x01: return "VGA 1"
        case 0x02: return "VGA 2"
        case 0x03: return "DVI 1"
        case 0x04: return "DVI 2"
        case 0x05: return String(localized: "Composite 1")
        case 0x06: return String(localized: "Composite 2")
        case 0x07: return String(localized: "S-Video 1")
        case 0x08: return String(localized: "S-Video 2")
        case 0x09: return String(localized: "Tuner 1")
        case 0x0A: return String(localized: "Tuner 2")
        case 0x0B: return String(localized: "Tuner 3")
        case 0x0C: return String(localized: "Component 1")
        case 0x0D: return String(localized: "Component 2")
        case 0x0E: return String(localized: "Component 3")
        case 0x0F: return "DisplayPort 1"
        case 0x10: return "DisplayPort 2"
        case 0x11: return "HDMI 1"
        case 0x12: return "HDMI 2"
        case 0x1B: return "USB-C"
        default:
            let hex = String(format: "0x%02X", code)
            return String(localized: "Input \(hex)")
        }
    }

    /// The SF Symbol for an input's kind.
    public static func symbol(for code: UInt8) -> String {
        switch code {
        case 0x0F, 0x10: return "rectangle.connected.to.line.below"
        case 0x11, 0x12: return "tv"
        case 0x1B: return "cable.connector"
        default: return "cable.connector.horizontal"
        }
    }

    /// The input a "Get VCP 0x60" answered. MCCS puts it in the low byte; some monitors put it in the high one, or
    /// set flags there. 0 is no input at all.
    public static func current(fromVCP value: UInt16) -> UInt8? {
        let low = UInt8(value & 0xFF)
        if low != 0 { return low }
        let high = UInt8(value >> 8)
        return high != 0 ? high : nil
    }

    /// The inputs a capabilities string lists for feature 0x60, in its order and each once; `nil` when it lists none
    /// (no `vcp(` section, or 0x60 without a list of values). See `DDCCapabilities.values(of:in:)`.
    public static func parseCapabilities(_ capabilities: String) -> [UInt8]? {
        DDCCapabilities.values(of: VCPCode.inputSource, in: capabilities)
    }

    /// The inputs a menu offers: the monitor's own list (or `common`), with the current input in it even when the
    /// list leaves it out.
    public static func menu(listed: [UInt8]?, current: UInt8?) -> [UInt8] {
        var inputs = listed ?? common
        if let current, !inputs.contains(current) { inputs.insert(current, at: 0) }
        return inputs
    }
}

/// Reading a monitor's capabilities string (`(prot(monitor)…vcp(02 10 14(05 08 0B) 60(0F 11) …)…)`).
public enum DDCCapabilities {
    /// The values a capabilities string lists for feature `code`, in its order and each once (0 left out); `nil` when
    /// it lists none (no `vcp(` section, or the feature without a list of values).
    ///
    /// Monitors write a list with or without spaces (`60(0F 11 12)`, `60(0F1112)`), in either case, and some nest
    /// other lists before it, so it is read as two-digit hex tokens at the right depth rather than by splitting on
    /// spaces.
    public static func values(of code: UInt8, in capabilities: String) -> [UInt8]? {
        let chars = Array(capabilities.lowercased())
        guard let start = range(of: Array("vcp("), in: chars) else { return nil }
        var index = start + 4
        var depth = 1
        var lastToken: UInt8?
        var collecting = false
        var found: [UInt8] = []
        while index < chars.count, depth > 0 {
            let char = chars[index]
            if char == "(" {
                depth += 1
                collecting = depth == 2 && lastToken == code
                index += 1
                continue
            }
            if char == ")" {
                if collecting { break }
                depth -= 1
                lastToken = nil
                index += 1
                continue
            }
            if char.isHexDigit, index + 1 < chars.count, chars[index + 1].isHexDigit,
               let value = UInt8(String(chars[index...index + 1]), radix: 16) {
                if collecting {
                    if value != 0, !found.contains(value) { found.append(value) }
                } else if depth == 1 {
                    lastToken = value
                }
                index += 2
                continue
            }
            index += 1
        }
        return collecting && !found.isEmpty ? found : nil
    }

    private static func range(of needle: [Character], in haystack: [Character]) -> Int? {
        guard haystack.count >= needle.count else { return nil }
        for start in 0...(haystack.count - needle.count) where Array(haystack[start..<start + needle.count]) == needle {
            // "vcp(" must not be the end of a longer word ("xvcp(").
            if start > 0, haystack[start - 1].isLetter { continue }
            return start
        }
        return nil
    }
}
