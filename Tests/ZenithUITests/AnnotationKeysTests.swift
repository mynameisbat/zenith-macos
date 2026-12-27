import AppKit
import Testing
import ZenithCore
@testable import ZenithUI

@MainActor
@Suite("AnnotationKeysTests")
struct AnnotationKeysTests {
    @Test("Shortcuts need exactly ⌘ (⇧⌘ only for redo)")
    func commands() {
        let expected: [String: AnnotationKeys.Command] = [
            "q": .quit, "w": .close, "c": .copy, "p": .pin, "s": .save, "z": .undo
        ]
        for (key, command) in expected {
            #expect(AnnotationKeys.command(flags: .command, characters: key) == command)
            #expect(AnnotationKeys.command(flags: [.command, .option], characters: key) == nil)
            #expect(AnnotationKeys.command(flags: [], characters: key) == nil)
        }
        #expect(AnnotationKeys.command(flags: [.command, .shift], characters: "Z") == .redo)
        #expect(AnnotationKeys.command(flags: [.command, .shift], characters: "s") == nil)
    }

    @Test("A letter or digit alone picks a tool or a colour; with ⌘, ⌃ or ⌥ it is left to the system")
    func choices() {
        func choice(_ key: String, _ flags: NSEvent.ModifierFlags = []) -> AnnotationKeys.Choice? {
            AnnotationKeys.choice(flags: flags, characters: key, strokeWidth: 4)
        }
        #expect(["p", "a", "r", "t", "b", "x", "c"].map { choice($0) } == [
            .tool(.pen), .tool(.arrow), .tool(.rectangle), .tool(.text), .tool(.blur), .tool(.redact), .tool(.crop)
        ])
        #expect(choice("P", .shift) == .tool(.pen))
        #expect(choice("1") == .color(0))
        #expect(choice("8") == .color(PresetColors.all.count - 1))
        for key in ["0", "9", "10", "y", ""] { #expect(choice(key) == nil, "\(key)") }
        for flags in [NSEvent.ModifierFlags.command, .control, .option] { #expect(choice("p", flags) == nil) }
    }

    @Test("The bracket keys step through the three stroke widths and stop at the ends")
    func strokeWidth() {
        func width(_ key: String, from current: CGFloat) -> AnnotationKeys.Choice? {
            AnnotationKeys.choice(flags: [], characters: key, strokeWidth: current)
        }
        #expect([2, 4, 8].map { width("[", from: $0) } == [.strokeWidth(2), .strokeWidth(2), .strokeWidth(4)])
        #expect([2, 4, 8].map { width("]", from: $0) } == [.strokeWidth(4), .strokeWidth(8), .strokeWidth(8)])
    }
}
