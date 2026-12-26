import AppKit
import ZenithCore
import ZenithFoundation

/// The composition root: the one place that names the `shared` objects Zenith starts, and the order it starts and
/// stops them in.
///
/// Building it starts nothing: a `shared` object is named only inside a step's closure, so that reading the steps (as
/// the tests do) does not create any of them.
@MainActor
package final class AppComposition {
    private var showWelcome = false
    private let menuBarIcon = MenuBarIconPresenter()
    private let systemActivity = SystemActivity()

    package init() {}

    package func makeRunner() -> LifecycleRunner {
        LifecycleRunner(launchSteps: launchSteps, quitSteps: quitSteps, quitBlocker: quitBlocker)
    }

    package var launchSteps: [LifecycleStep] {
        [
            LifecycleStep("log.launch", start: {
                ZenithLog.logger(.app).notice("Application did finish launching in accessory mode.")
            }),
            // Read before any other step runs.
            LifecycleStep("gettingStarted.decide", start: {
                self.showWelcome = GettingStartedController.shared.shouldPresentAtLaunch()
            }),
            LifecycleStep("errors.presenter", start: {
                ErrorReporter.shared.setPresenter(Self.errorPresenter { message in
                    ToastHUDController.shared.show(verbatim: message, icon: "exclamationmark.triangle.fill")
                })
            }),
            LifecycleStep("app.repositoryIcon", start: {
                RepositoryIcon.useOutsideBundle()
            }),
            // Reassert accessory activation policy for LaunchServices / login items
            LifecycleStep("app.activationPolicy", start: {
                NSApplication.shared.setActivationPolicy(.zenith)
            }),
            // Disable macOS automatic termination so closing Settings never kills the background app
            LifecycleStep("app.automaticTermination", start: {
                ProcessInfo.processInfo.disableAutomaticTermination("Zenith persistent menu bar accessory")
            }),
            // Configure Settings window content provider
            LifecycleStep("settings.content", start: {
                SettingsWindowController.shared.configureDefaultContent()
            }),
            // Setup persistent Menu Bar status item & dropdown menu (F42, F43)
            // The icon is there only if Settings asks for it or the island has no Tools tab (`needsMenuBarIcon`):
            // otherwise everything is reached from the island.
            LifecycleStep("menuBar.actions", start: {
                MenuBarRouting.wire(MenuBarController.shared)
            }),
            menuBarIconStep,
            // Before what it tells to rest: whether the screen is locked, asleep or another user's.
            systemActivityStep,
            // Start background clipboard monitoring (F01)
            clipboardStep,
            // Register global hotkeys (F06, F13, F14)
            hotKeysStep,
            // Before the island is set up: what a Zenith that ended without quitting left on the shelf.
            shelfFilesStep,
            // Launch Zenith Dynamic Island & Floating Pill
            islandStep,
            // Undo a system proxy left behind by an earlier crash before it leaves the user without internet
            systemProxyStep,
            photoCleanerStep,
            // Cleaner's scheduled scan: off by default, scans only, never deletes
            LifecycleStep("cleaner.scheduledScan", start: {
                ScheduledCleanerScanController.start()
            }),
            // daily update check: on by default, installs only after the user's click
            LifecycleStep("updates.dailyCheck", start: {
                UpdateController.start()
            }),
            keepAwakeStep,
            // looks at the displays again on a change, once the Displays page has been opened
            LifecycleStep("displays.observeScreenChanges", start: {
                DisplayBrightnessService.shared.startObservingScreenChanges()
            }),
            softwareDimmingStep,
            // external displays follow the built-in one, if that was on
            LifecycleStep("displays.follow", start: {
                DisplayBrightnessService.shared.startFollowingIfEnabled()
            }),
            // the virtual display, if it was on when Zenith last ran
            LifecycleStep("virtualDisplay.restore", start: {
                VirtualDisplayService.shared.restoreAtLaunch()
            }),
            // a newer Zenith may have changed the status line script
            LifecycleStep("claudeStatusLine.refresh", start: {
                ClaudeCodeStatusLineBridge.shared.refreshScriptIfInstalled()
            }),
            cleaningModeStep,
            snippetsStep,
            // AI agents on the island: off by default, reads local logs only
            LifecycleStep("aiAgents.start", start: {
                AIAgentsCoordinator.shared.start()
            }),
            LifecycleStep("gettingStarted.show", start: {
                if self.showWelcome { GettingStartedController.shared.show() }
            })
        ]
    }

    package var quitSteps: [LifecycleStep] {
        [
            LifecycleStep("log.quit", stop: {
                ZenithLog.logger(.app).notice("Application will terminate. Releasing resources.")
            }),
            cleaningModeStep,
            // The system proxy goes back before the server it points at stops.
            systemProxyStep,
            LifecycleStep("proxyServer", stop: {
                LocalProxyServer.shared.stop()
            }),
            keepAwakeStep,
            softwareDimmingStep,
            photoCleanerStep,
            islandStep,
            shelfFilesStep,
            clipboardStep,
            menuBarIconStep,
            hotKeysStep,
            snippetsStep
        ]
    }

    /// A running recording is finished and saved first, and one that is being saved gets to its end: an unfinished
    /// file would not play.
    package var quitBlocker: QuitBlocker {
        QuitBlocker(
            "recording.finish",
            isPending: { ScreenRecorder.shared.hasUnsavedRecording },
            finish: { await ScreenRecorder.shared.stop() }
        )
    }

    /// A notice carries the error's text for the user, never its private detail.
    package static func errorPresenter(
        show: @escaping @MainActor @Sendable (String) -> Void
    ) -> ErrorReporter.Presenter {
        { report in show(report.message) }
    }

    // MARK: - Steps with work at both ends

    private var menuBarIconStep: LifecycleStep {
        LifecycleStep(
            "menuBar.icon",
            start: { self.menuBarIcon.start(menuBar: MenuBarController.shared, settings: IslandWidgetSettings.shared) },
            stop: { MenuBarController.shared.teardown() }
        )
    }

    private var systemActivityStep: LifecycleStep {
        LifecycleStep("system.activity", start: {
            self.systemActivity.addObserver { isVisible in
                ZenithIslandState.shared.isSystemVisible = isVisible
                ZenithIslandWindowController.shared.systemVisibilityChanged(isVisible)
                DisplayBrightnessService.shared.setSystemVisible(isVisible)
                PasteboardMonitor.shared.setSystemVisible(isVisible)
                KeepAwakeService.shared.setSystemVisible(isVisible)
                FocusTimerService.shared.setSystemVisible(isVisible)
            }
            ZenithIslandWindowController.shared.onSignOfUse = { self.systemActivity.noteUse() }
            self.systemActivity.start()
        })
    }

    private var clipboardStep: LifecycleStep {
        LifecycleStep(
            "clipboard.monitoring",
            start: {
                ClipboardStore.shared.soundService = AudioFeedbackManager.shared
                ClipboardStore.shared.startMonitoring()
            },
            stop: { ClipboardStore.shared.stopMonitoring() }
        )
    }

    private var hotKeysStep: LifecycleStep {
        LifecycleStep(
            "hotKeys",
            start: {
                GlobalHotKeyWiring.register(with: HotKeyConfigurator.shared, onUse: { self.systemActivity.noteUse() })
            },
            stop: { HotKeyManager.shared.unregisterAll() }
        )
    }

    private var shelfFilesStep: LifecycleStep {
        LifecycleStep(
            "shelf.files",
            start: { ShelfFileStore.shared.discardLeftovers() },  // of a Zenith that ended without quitting
            stop: { ShelfFileStore.shared.discardAll() }  // the shelf ends with the process, and with it the files made for it
        )
    }

    private var islandStep: LifecycleStep {
        LifecycleStep(
            "island",
            start: { ZenithIslandWindowController.shared.setup() },
            stop: { ZenithIslandWindowController.shared.teardown() }
        )
    }

    private var systemProxyStep: LifecycleStep {
        LifecycleStep(
            "systemProxy",
            start: {
                let shieldPort = UInt16(clamping: PrivacyShieldStatistics.shared.port)
                Task.detached(priority: .utility) {
                    _ = SystemProxyManager.shared.recoverFromUncleanShutdown(legacyPort: shieldPort)
                }
            },
            stop: {
                if SystemProxyManager.shared.hasPendingRestore {
                    _ = SystemProxyManager.shared.disableProxySynchronously()
                }
            }
        )
    }

    private var photoCleanerStep: LifecycleStep {
        LifecycleStep(
            "photoCleaner.scheduling",
            start: { PhotoCleanerWindowController.shared.startScheduling() },
            stop: { PhotoCleanerWindowController.shared.stopScheduling() }
        )
    }

    private var keepAwakeStep: LifecycleStep {
        LifecycleStep(
            "keepAwake",
            start: { KeepAwakeHotKeyController.shared.apply() },  // keep awake's shortcut: off by default
            stop: { KeepAwakeService.shared.stop() }  // release the power assertion; the Mac may sleep again
        )
    }

    private var softwareDimmingStep: LifecycleStep {
        LifecycleStep(
            "displays.softwareDimming",
            // software dimming ends with the process: put back what was dimmed last time
            start: { DisplayBrightnessService.shared.restoreSavedDimming() },
            stop: { GammaDimmer.shared.restoreAll() }  // software-dimmed displays get their own gamma back
        )
    }

    private var cleaningModeStep: LifecycleStep {
        LifecycleStep(
            "cleaningMode",
            start: { CleaningModeCoordinator.shared.configure() },  // full-screen windows, and the shortcut if Settings turned it on
            stop: { CleaningModeController.shared.end(.appQuit) }  // releases the event tap
        )
    }

    private var snippetsStep: LifecycleStep {
        LifecycleStep(
            "snippets.expansion",
            start: { SnippetExpansionService.shared.refresh() },  // typed snippet expansion: off by default, needs Accessibility
            stop: { SnippetExpansionService.shared.stop() }
        )
    }
}
