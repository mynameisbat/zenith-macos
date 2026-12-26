import AppKit
import ZenithCore

/// What each entry of the menu bar icon does.
@MainActor
enum MenuBarRouting {
    static func wire(_ menuBar: MenuBarController) {
        menuBar.onClipboardHistory = {
            ClipboardPanelController.shared.toggle()
        }

        menuBar.onCaptureArea = {
            CaptureOverlayController.shared.startAreaCapture { image in
                guard let image = image else { return }
                AnnotationWindowController.shared.present(image: image)
            }
        }

        menuBar.onCaptureFullscreen = {
            CaptureOverlayController.shared.captureFullscreen { image in
                guard let image = image else { return }
                AnnotationWindowController.shared.present(image: image)
            }
        }

        menuBar.onRecordScreen = {
            ScreenRecordingCoordinator.shared.toggle()
        }

        menuBar.onScrollingCapture = {
            ScrollingCaptureCoordinator.shared.toggle()
        }

        menuBar.onClearHistory = {
            ClipboardStore.shared.clear()
            ToastHUDController.shared.show(message: "History Cleared", icon: "trash.fill")
        }

        menuBar.onTogglePrivacyShield = {
            PrivacyShieldController.shared.toggle()
        }

        menuBar.onShowPreferences = {
            SettingsWindowController.shared.configureDefaultContent()
            SettingsWindowController.shared.show()
        }

        menuBar.onQuit = {
            AppDelegate.isExplicitQuit = true
            NSApp.terminate(nil)
        }

        menuBar.onStatusItemClick = { button in
            ZenithCommandHubController.shared.toggle(relativeTo: button)
        }
    }
}
