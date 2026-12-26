import AppKit

/// Work that has to reach its end before the app may quit.
@MainActor
package struct QuitBlocker {
    package let name: String
    package let isPending: @MainActor () -> Bool
    package let finish: @MainActor () async -> Void

    package init(
        _ name: String,
        isPending: @escaping @MainActor () -> Bool,
        finish: @escaping @MainActor () async -> Void
    ) {
        self.name = name
        self.isPending = isPending
        self.finish = finish
    }
}

/// Runs the lifecycle steps in the order given. Quitting has a list of its own: its order is not the reverse of the
/// launch order.
@MainActor
package struct LifecycleRunner {
    package let launchSteps: [LifecycleStep]
    package let quitSteps: [LifecycleStep]
    package let quitBlocker: QuitBlocker

    package init(launchSteps: [LifecycleStep], quitSteps: [LifecycleStep], quitBlocker: QuitBlocker) {
        self.launchSteps = launchSteps
        self.quitSteps = quitSteps
        self.quitBlocker = quitBlocker
    }

    package func launch() {
        for step in launchSteps { step.start() }
    }

    package func quit() {
        for step in quitSteps { step.stop?() }
    }

    /// The answer to `applicationShouldTerminate`. `reply` is called only after a `.terminateLater`, once the pending
    /// work has ended.
    package func terminationReply(reply: @escaping @MainActor () -> Void) -> NSApplication.TerminateReply {
        if quitBlocker.isPending() {
            Task { @MainActor in
                await quitBlocker.finish()
                reply()
            }
            return .terminateLater
        }
        // Allow clean termination when requested by user (⌘Q, Quit menu) or macOS System Settings ("Quit & Reopen")
        return .terminateNow
    }
}
