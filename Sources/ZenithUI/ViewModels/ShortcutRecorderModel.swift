import AppKit
import Foundation
import Observation
import ZenithCore

/// Model managing interactive hotkey recording and NSEvent monitor lifecycle.
@MainActor
@Observable
public final class ShortcutRecorderModel {
    public var isRecording: Bool = false
    @ObservationIgnored private var monitor: Any?

    /// The app's own key presses: `NSEvent.addLocalMonitorForEvents`, replaced by tests.
    @ObservationIgnored private let addMonitor: (@escaping (NSEvent) -> NSEvent?) -> Any?
    @ObservationIgnored private let removeMonitor: (Any) -> Void

    public init(
        addMonitor: @escaping (@escaping (NSEvent) -> NSEvent?) -> Any? = {
            NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: $0)
        },
        removeMonitor: @escaping (Any) -> Void = { NSEvent.removeMonitor($0) }
    ) {
        self.addMonitor = addMonitor
        self.removeMonitor = removeMonitor
    }

    isolated deinit {
        if let monitor { removeMonitor(monitor) }
    }

    public func startRecording(id: String, title: String, onUpdate: @escaping (HotKeyDefinition) -> Bool) {
        guard !isRecording else { return }
        isRecording = true

        monitor = addMonitor { [weak self] event in
            guard let self = self else { return event }

            // Escape (53) cancels recording
            if event.keyCode == 53 {
                self.stopRecording()
                return nil
            }

            let flags = CarbonModifierFlags(nsModifierFlags: event.modifierFlags)
            // Require at least one command, option, or control modifier
            guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
                return nil
            }

            let formatted = HotKeyParser.format(keyCode: UInt32(event.keyCode), carbonModifiers: flags.rawValue)
            let newDef = HotKeyDefinition(
                id: id,
                name: title,
                keyCode: UInt32(event.keyCode),
                carbonModifiers: flags.rawValue,
                keyEquivalent: formatted
            )

            let success = onUpdate(newDef)
            if success {
                self.stopRecording()
            }
            return nil
        }
    }

    public func stopRecording() {
        if let monitor { removeMonitor(monitor) }
        monitor = nil
        isRecording = false
    }
}
