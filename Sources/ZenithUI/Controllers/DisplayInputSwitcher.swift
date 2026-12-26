import AppKit
import ZenithCore

/// Switches a monitor to another input after asking: this Mac's picture leaves that display, and only the display's
/// own buttons bring it back. Settings → Displays and the island's Displays page both come here.
@MainActor
enum DisplayInputSwitcher {
    static func choose(_ code: UInt8, for display: ControlledDisplay, service: DisplayBrightnessService) {
        guard code != display.inputSource else { return }
        let input = DisplayInputSource.name(for: code)
        let isOnlyDisplay = service.displays.count == 1
        let message = isOnlyDisplay
            ? String(localized: "It is this Mac's only display: there will be no picture until the display is switched back with its own buttons.")
            : String(localized: "This Mac's picture leaves that display until it is switched back with the display's own buttons. If nothing is connected to \(input), the display may switch back by itself.")
        let confirmed = DestructiveConfirmation.confirm(
            verbatimTitle: String(localized: "Switch “\(display.name)” to \(input)?"),
            message: message,
            destructiveTitle: String(localized: "Switch Input")
        )
        guard confirmed else { return }
        service.selectInput(code, for: display.id)
    }
}
