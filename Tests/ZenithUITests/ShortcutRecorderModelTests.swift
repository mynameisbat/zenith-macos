import AppKit
import Testing
import ZenithCore
import ZenithTestSupport
@testable import ZenithUI

/// The handler is fed made-up events: nothing is posted and no monitor is installed.
@MainActor
@Suite("ShortcutRecorderModelTests")
struct ShortcutRecorderModelTests {
    private final class Monitors {
        var handlers: [(NSEvent) -> NSEvent?] = []
        var removed = 0

        @MainActor
        func model() -> ShortcutRecorderModel {
            ShortcutRecorderModel(
                addMonitor: { self.handlers.append($0); return self.handlers.count },
                removeMonitor: { _ in self.removed += 1 }
            )
        }
    }

    private func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        ))
    }

    @Test("Takes the first key with ⌘, ⌥ or ⌃, swallows the others, and lets go of its monitor")
    func records() throws {
        let monitors = Monitors()
        let model = monitors.model()
        var taken: [HotKeyDefinition] = []
        model.startRecording(id: "action", title: "Action") { taken.append($0); return true }
        model.startRecording(id: "other", title: "Other") { _ in true }
        #expect(monitors.handlers.count == 1, "one recording at a time")
        #expect(model.isRecording)

        let handler = try #require(monitors.handlers.first)
        let plain = try key(40), shifted = try key(40, .shift), full = try key(40, [.command, .shift])
        #expect(handler(plain) == nil)
        #expect(handler(shifted) == nil)
        #expect(taken.isEmpty && model.isRecording)

        #expect(handler(full) == nil)
        let definition = try #require(taken.first)
        #expect(definition.id == "action" && definition.name == "Action" && definition.keyCode == 40)
        #expect(definition.carbonModifiers == CarbonModifierFlags([.command, .shift]).rawValue)
        #expect(!model.isRecording)
        #expect(monitors.removed == 1)
    }

    @Test("A refused shortcut keeps the recorder waiting for another")
    func refused() throws {
        let monitors = Monitors()
        let model = monitors.model()
        model.startRecording(id: "action", title: "Action") { _ in false }
        let handler = try #require(monitors.handlers.first)
        _ = handler(try key(40, .command))
        #expect(model.isRecording)
        #expect(monitors.removed == 0)
    }

    @Test("Escape cancels without taking a key")
    func escape() throws {
        let monitors = Monitors()
        let model = monitors.model()
        var updates = 0
        model.startRecording(id: "action", title: "Action") { _ in updates += 1; return true }
        let handler = try #require(monitors.handlers.first)
        let escape = try key(53, .command)
        #expect(handler(escape) == nil)
        #expect(updates == 0)
        #expect(!model.isRecording)
        #expect(monitors.removed == 1)
    }

    @Test("A recorder that goes away takes its monitor with it")
    func released() async {
        let monitors = Monitors()
        var model: ShortcutRecorderModel? = monitors.model()
        model?.startRecording(id: "action", title: "Action") { _ in true }
        model = nil
        #expect(await waitUntil { monitors.removed == 1 })
    }
}
