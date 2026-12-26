import AppKit
@testable import ZenithCore

@main @MainActor
struct PhotoDesktop {
    enum Failure: Error { case window, scan, keyboard, closure, retainedWindow, retainedModel, memory }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task { @MainActor in
            do {
                try await checkLifecycle()
                exit(0)
            } catch {
                print("Desktop check failed at", error)
                exit(1)
            }
        }
        app.run()
    }

    private final class Session {
        weak var window: PhotoWindow?
        weak var model: PhotoCleanerModel?
    }

    static func checkLifecycle() async throws {
        let controller = PhotoCleanerWindowController { PhotoCleanerModel(writes: nil) }
        let offscreen = CommandLine.arguments.contains("--offscreen")
        let profile = CommandLine.arguments.contains("--profile")
        for iteration in 0..<20 {
            let session = Session()
            try await exercise(controller, session: session, visible: !offscreen && iteration == 0)
            guard controller.window == nil, controller.activity == nil else { throw Failure.closure }
            // Allow AppKit to drain deferred view updates before testing object lifetimes.
            let deadline = ContinuousClock.now + .seconds(3)
            while (session.window != nil || session.model != nil) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard session.window == nil else { throw Failure.retainedWindow }
            guard session.model == nil else { throw Failure.retainedModel }
            if profile {
                print("released \(iteration+1) \(try residentBytes())")
                try await Task.sleep(for: .seconds(1))
            }
        }
        let mode = offscreen ? "offscreen" : "keyWindow duplicatePreview reviewOnly"
        print("PASS \(mode) closed=20 released=20 writes=0")
    }

    // Sample only this test process, after both weak references have cleared.
    private static func residentBytes() throws -> UInt64 {
        var value = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: value) / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &value) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS, value.resident_size > 0 else { throw Failure.memory }
        return UInt64(value.resident_size)
    }

    private static func exercise(_ controller: PhotoCleanerWindowController, session: Session, visible: Bool) async throws {
        guard let window = controller.presentationWindow() as? PhotoWindow, let model = window.model
        else { throw Failure.window }
        session.window = window
        session.model = model
        defer { window.close() }
        window.ignoresMouseEvents = true
        let source = PhotoSourceID.folder(volume: "fixture", root: "example")
        let files = try PhotoFixtures.f100().files.prefix(2)
        let items = files.compactMap { file in
            PhotoAsset(id: .file(volume: "fixture", resource: file.name), sources: [source],
                       revision: "1", name: file.name, byteCount: Int64(file.data.count))
        }
        let originals = Dictionary(uniqueKeysWithValues: zip(items.map(\.id), files.map(\.data)))
        model.replaceSources([FakePhotoSource(id: source, assets: items, originals: originals, access: .authorized)],
                             folders: [source: URL(fileURLWithPath: "/Fixture")])
        await model.scan()
        guard model.exactCount == 1, model.policy.selected.isEmpty else { throw Failure.scan }
        guard visible else { return }
        controller.show()
        let deadline = ContinuousClock.now + .seconds(4)
        while !window.isKeyWindow && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            if NSApp.isActive && !window.isKeyWindow { window.makeKey() }
        }
        print("Desktop active", NSApp.isActive, "visible", window.isVisible, "key", window.isKeyWindow)
        guard window.isVisible, window.isKeyWindow, controller.window === window else { throw Failure.window }
        func send(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
            else { throw Failure.keyboard }
            window.sendEvent(event)
        }
        try send(49, " ")
        guard model.layer == .preview else { throw Failure.keyboard }
        try await Task.sleep(for: .milliseconds(500))
        try send(53, "\u{1b}")
        try send(0, "a", .command)
        try send(51, "\u{7f}", .command)
        guard model.layer == .review, model.policy.selected.count == 1,
              !model.canSubmit, model.report == nil else { throw Failure.keyboard }
        try await Task.sleep(for: .milliseconds(500))
    }
}
