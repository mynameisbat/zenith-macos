import AppKit

/// The NSApplicationDelegate. What happens at launch and at quit is in `AppLifecycle/AppComposition`.
@MainActor
package final class AppDelegate: NSObject, NSApplicationDelegate {
    package static var isExplicitQuit = false

    private let lifecycle = AppComposition().makeRunner()

    override package init() {
        super.init()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        lifecycle.launch()
    }

    /// Zenith was opened again while it runs (Finder, Spotlight, the Dock). With no menu bar icon this is the way
    /// in that always exists: show Zenith's Settings window.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if GettingStartedController.shared.isVisible {
            GettingStartedController.shared.show()
        } else {
            ZenithToolActions.openSettings()
        }
        return false
    }

    public func applicationWillTerminate(_ notification: Notification) {
        lifecycle.quit()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        lifecycle.terminationReply { NSApp.reply(toApplicationShouldTerminate: true) }
    }
}
