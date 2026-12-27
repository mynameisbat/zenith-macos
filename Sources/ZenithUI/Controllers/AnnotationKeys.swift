import AppKit
import ZenithCore

/// What the keys pressed in the annotation editor mean. The caller sends keys to the text field while one is open.
@MainActor
enum AnnotationKeys {
    /// With ⌘.
    enum Command: Equatable {
        case quit, close, copy, pin, save, undo, redo
    }

    /// A key on its own.
    enum Choice: Equatable {
        case tool(AnnotationTool)
        case color(Int)
        case strokeWidth(CGFloat)
    }

    /// `flags` are the device-independent modifier flags.
    static func command(flags: NSEvent.ModifierFlags, characters: String) -> Command? {
        let key = characters.lowercased()
        if flags == [.command, .shift] { return key == "z" ? .redo : nil }
        guard flags == .command else { return nil }
        switch key {
        case "q": return .quit
        case "w": return .close
        case "c": return .copy        // Copy & Dismiss
        case "p": return .pin         // Pin to the screen & Dismiss
        case "s": return .save        // Save & Dismiss
        case "z": return .undo
        default: return nil
        }
    }

    static func choice(flags: NSEvent.ModifierFlags, characters: String, strokeWidth: CGFloat) -> Choice? {
        // If Command, Control, or Option is pressed, let keyEquivalent / system menu handle it
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        switch characters.lowercased() {
        case "p": return .tool(.pen)
        case "a": return .tool(.arrow)
        case "r": return .tool(.rectangle)
        case "t": return .tool(.text)
        case "b": return .tool(.blur)
        case "x": return .tool(.redact)
        case "c": return .tool(.crop)
        case "[": return .strokeWidth(strokeWidth > 4.0 ? 4.0 : 2.0)
        case "]": return .strokeWidth(strokeWidth < 4.0 ? 4.0 : 8.0)
        case let key:
            guard let digit = Int(key), digit >= 1, digit <= PresetColors.all.count else { return nil }
            return .color(digit - 1)
        }
    }
}
