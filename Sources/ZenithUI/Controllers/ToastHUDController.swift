import AppKit
import SwiftUI
import ZenithCore

/// Non-activating floating panel used for ephemeral toast notifications.
public final class ToastHUDPanel: NSPanel {
    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

/// Controller presenting ephemeral mini HUD notifications (e.g. "Copied to Clipboard!", "Saved to Disk!")
/// that automatically fade out after 1.5 seconds without stealing focus.
@MainActor
public final class ToastHUDController: NSObject {
    public static let shared = ToastHUDController()

    private var panel: ToastHUDPanel?
    private var dismissWorkItem: DispatchWorkItem?

    override private init() {
        super.init()
    }

    /// Shows the ephemeral HUD with message and SF Symbol icon.
    /// When Dynamic Island is enabled, alerts are routed exclusively through the Dynamic Island capsule
    /// to eliminate duplicate notifications. Otherwise, falls back to the floating toast panel.
    /// Shows a message from the string table (a literal, with or without interpolated values); the subtitle is shown
    /// as it is (usually an error description, already localized by the system).
    public func show(message: String.LocalizationValue, icon: String = "checkmark.circle.fill", subtitle: String? = nil) {
        show(verbatim: String(localized: message), icon: icon, subtitle: subtitle)
    }

    /// Shows text that is already in the user's language.
    public func show(verbatim message: String, icon: String = "checkmark.circle.fill", subtitle: String? = nil) {
        // A full-screen app has taken the island off the display; the floating panel still shows there.
        guard ZenithIslandState.shared.showsNotices else {
            showFloating(message: message, icon: icon, subtitle: subtitle)
            return
        }
        dismissWorkItem?.cancel()
        if let panel = panel, panel.isVisible {
            panel.orderOut(nil)
        }
        // Read aloud by `triggerAlert`, which comes back to the floating panel if an app has just taken the display.
        let text = IslandNoticeText.split(title: message, subtitle: subtitle)
        ZenithIslandState.shared.triggerAlert(icon: icon, title: text.title, subtitle: text.subtitle)
    }

    /// Shows the floating panel whatever the island is doing, for `duration` seconds but never less than a toast.
    func showFloating(message: String, icon: String, subtitle: String? = nil, duration: TimeInterval = 0) {
        dismissWorkItem?.cancel()
        let subtitle = subtitle.flatMap { $0.isEmpty ? nil : $0 }
        AccessibilityAnnouncer.announce(subtitle.map { "\(message). \($0)" } ?? message)

        if panel == nil {
            let toastPanel = ToastHUDPanel(
                contentRect: NSRect(x: 0, y: 0, width: 220, height: 44),
                styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            toastPanel.isFloatingPanel = true
            toastPanel.level = .floating
            toastPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            toastPanel.isOpaque = false
            toastPanel.backgroundColor = .clear
            toastPanel.hasShadow = true
            toastPanel.isReleasedWhenClosed = false
            toastPanel.ignoresMouseEvents = true
            self.panel = toastPanel
        }

        guard let panel = panel else { return }

        let contentView = ToastHUDContentView(message: message, icon: icon, subtitle: subtitle)
        let hosted = NSHostingView(rootView: contentView)
        hosted.autoresizingMask = [.width, .height]
        panel.contentView = hosted

        // Position at top center of main display
        let screen = NSScreen.main ?? NSScreen.screens.first
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let longestLine = max(message.count * 8, (subtitle?.count ?? 0) * 7)
        let toastWidth: CGFloat = max(220, min(420, CGFloat(longestLine + 60)))
        let toastHeight = ToastHUDContentView.height(message: message, icon: icon, subtitle: subtitle, width: toastWidth)
        let x = vf.midX - toastWidth / 2
        var y = vf.maxY - 26 - toastHeight
        if let page = ZenithIslandState.shared.page {
            // The island has grown into a page and covers the usual spot: show the toast just under the page, above it.
            let pageFrame = ZenithIslandWindowController.shared.currentGeometry.expandedFrame(page: page, showsDock: true)
            y = max(vf.minY + 20, pageFrame.minY - 12 - toastHeight)
            panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        } else {
            panel.level = .floating
        }
        panel.setFrame(NSRect(x: x, y: y, width: toastWidth, height: toastHeight), display: true)

        panel.alphaValue = 0.0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1.0
        }

        // Only the panel: by then the island may be back with a notice of its own.
        let workItem = DispatchWorkItem { [weak self] in
            self?.fadeOutPanel()
        }
        self.dismissWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1.5, duration), execute: workItem)
    }

    /// Fades out and dismisses the HUD.
    public func dismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil

        if ZenithIslandState.shared.isEnabled {
            ZenithIslandState.shared.dismissAlert()
        }
        fadeOutPanel()
    }

    private func fadeOutPanel() {
        guard let panel = panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.20
            panel.animator().alphaValue = 0.0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.panel?.orderOut(nil)
            }
        }
    }
}

/// Visual content for the Toast HUD.
public struct ToastHUDContentView: View {
    public let message: String
    public let icon: String
    public let subtitle: String?

    public init(message: String, icon: String = "checkmark.circle.fill", subtitle: String? = nil) {
        self.message = message
        self.icon = icon
        self.subtitle = subtitle
    }

    /// 44 points for a message alone; a subtitle adds its own lines, two at most.
    static func height(message: String, icon: String, subtitle: String?, width: CGFloat) -> CGFloat {
        guard subtitle != nil else { return 44 }
        let content = ToastHUDContentView(message: message, icon: icon, subtitle: subtitle)
        return max(44, NSHostingController(rootView: content).sizeThatFits(in: NSSize(width: width, height: 200)).height.rounded(.up))
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .zenithMaterial(cornerRadius: 8)
    }
}
