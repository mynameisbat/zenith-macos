// Exact numbers: a test fails when one is exceeded and when one could be lowered. Paths are under `Sources/`.
// Regenerate with:
//   ZENITH_PRINT_ARCHITECTURE_BASELINE=1 swift test --filter printBaseline
enum ArchitectureBaseline {
    /// Core files that import SwiftUI, which the module table does not give Core.
    static let coreSwiftUIImports: [String: Int] = [
        "ZenithCore/Features/Island/FocusTimerService.swift": 1,
        "ZenithCore/Features/Island/SpringAnimationTokens.swift": 1,
        "ZenithCore/Features/Island/ZenithIslandState.swift": 1,
        "ZenithCore/Features/NowPlaying/ArtworkPalette.swift": 1,
        "ZenithCore/Features/NowPlaying/NowPlayingModel.swift": 1
    ]

    /// Uses of `@unchecked Sendable` and `nonisolated(unsafe)`.
    static let uncheckedSendable: [String: Int] = [
        "ZenithCore/Features/AIAgents/AIAgentMonitor.swift": 2,
        "ZenithCore/Features/Cleaner/AppUninstallerService.swift": 1,
        "ZenithCore/Features/Cleaner/BinarySlimmerService.swift": 1,
        "ZenithCore/Features/Cleaner/ProjectPurgeService.swift": 1,
        "ZenithCore/Features/Cleaner/SystemCleaningHistoryTracker.swift": 1,
        "ZenithCore/Features/Cleaner/SystemOptimizerService.swift": 1,
        "ZenithCore/Features/Clipboard/ClipboardCardContent.swift": 1,
        "ZenithCore/Features/Clipboard/PasteboardMonitor.swift": 1,
        "ZenithCore/Features/Displays/DisplayPreferences.swift": 1,
        "ZenithCore/Features/Displays/IOAVServiceTransport.swift": 1,
        "ZenithCore/Features/Island/CalendarWidgetModel.swift": 1,
        "ZenithCore/Features/NowPlaying/NowPlayingAdapterSource.swift": 1,
        "ZenithCore/Features/PrivacyShield/SystemProxyManager.swift": 1,
        "ZenithCore/Features/Recording/ScreenCaptureKitRecordingBackend.swift": 2,
        "ZenithCore/Features/Settings/SettingsStore.swift": 1,
        "ZenithCore/Features/Sound/AudioFeedbackManager.swift": 1,
        "ZenithCore/Shared/ImageThumbnailService.swift": 1
    ]

    /// Processes started outside `ZenithFoundation/Process`.
    static let processLaunches: [String: Int] = [
        "ZenithCore/Features/NowPlaying/NowPlayingAdapterSource.swift": 1,
        "ZenithCore/Features/PrivacyShield/ProxyWatchdog.swift": 1,
        "ZenithCore/Features/Updates/RelaunchHelper.swift": 1
    ]

    /// Files over 600 lines: their length, rounded up to 50, so that not every small edit touches this list.
    static let longFiles: [String: Int] = [:]

    /// `static let shared` declarations.
    static let singletons: [String: Int] = [
        "ZenithCore/Features/AIAgents/AIAgentMonitor.swift": 1,
        "ZenithCore/Features/AIAgents/AIAgentSettings.swift": 1,
        "ZenithCore/Features/AIAgents/ClaudeCodeStatusLineBridge.swift": 1,
        "ZenithCore/Features/Capture/ImageExportService.swift": 1,
        "ZenithCore/Features/Cleaner/AppUninstallerService.swift": 1,
        "ZenithCore/Features/Cleaner/BinarySlimmerService.swift": 1,
        "ZenithCore/Features/Cleaner/CleanerScanScheduler.swift": 2,
        "ZenithCore/Features/Cleaner/CleanerWhitelistService.swift": 1,
        "ZenithCore/Features/Cleaner/CleanupToolModel.swift": 1,
        "ZenithCore/Features/Cleaner/ExternalDriveSanitizerService.swift": 1,
        "ZenithCore/Features/Cleaner/HeavyStorageInsightService.swift": 1,
        "ZenithCore/Features/Cleaner/InstallerPurgeService.swift": 1,
        "ZenithCore/Features/Cleaner/OrphanedAppLeftoversService.swift": 1,
        "ZenithCore/Features/Cleaner/ProjectPurgeService.swift": 1,
        "ZenithCore/Features/Cleaner/SystemCleanerService.swift": 1,
        "ZenithCore/Features/Cleaner/SystemCleaningHistoryTracker.swift": 1,
        "ZenithCore/Features/Cleaner/SystemOptimizerService.swift": 1,
        "ZenithCore/Features/CleaningMode/CleaningModeController.swift": 1,
        "ZenithCore/Features/CleaningMode/CleaningModeSettings.swift": 1,
        "ZenithCore/Features/Clipboard/AutoPasteService.swift": 1,
        "ZenithCore/Features/Clipboard/ClipboardAutoClearController.swift": 1,
        "ZenithCore/Features/Clipboard/ClipboardCardContent.swift": 1,
        "ZenithCore/Features/Clipboard/ClipboardPrivacySettings.swift": 1,
        "ZenithCore/Features/Clipboard/ClipboardStore.swift": 1,
        "ZenithCore/Features/Clipboard/KeyboardNavigationEngine.swift": 1,
        "ZenithCore/Features/Clipboard/PasteboardMonitor.swift": 1,
        "ZenithCore/Features/CommandHub/MenuBarController.swift": 1,
        "ZenithCore/Features/CommandHub/ZenithCommandHubModel.swift": 1,
        "ZenithCore/Features/Displays/DisplayBrightnessService.swift": 1,
        "ZenithCore/Features/Displays/DisplayModeService.swift": 1,
        "ZenithCore/Features/Displays/DisplayPreferences.swift": 1,
        "ZenithCore/Features/Displays/DisplaySeams.swift": 1,
        "ZenithCore/Features/Displays/VirtualDisplayService.swift": 1,
        "ZenithCore/Features/Homebrew/HomebrewManagerModel.swift": 1,
        "ZenithCore/Features/HotKeys/HotKeyConfigurator.swift": 1,
        "ZenithCore/Features/HotKeys/HotKeyManager.swift": 2,
        "ZenithCore/Features/Island/CalendarWidgetModel.swift": 1,
        "ZenithCore/Features/Island/FocusTimerService.swift": 1,
        "ZenithCore/Features/Island/IslandWidgets.swift": 1,
        "ZenithCore/Features/Island/PowerSourceMonitorService.swift": 1,
        "ZenithCore/Features/Island/ShelfFileStore.swift": 1,
        "ZenithCore/Features/Island/ZenithIslandState.swift": 1,
        "ZenithCore/Features/KeepAwake/KeepAwakeService.swift": 3,
        "ZenithCore/Features/NowPlaying/NowPlayingService.swift": 1,
        "ZenithCore/Features/Ports/PortManagerModel.swift": 1,
        "ZenithCore/Features/PrivacyShield/DoHResolver.swift": 1,
        "ZenithCore/Features/PrivacyShield/LocalProxyServer.swift": 1,
        "ZenithCore/Features/PrivacyShield/PrivacyShieldStatistics.swift": 1,
        "ZenithCore/Features/PrivacyShield/SystemProxyManager.swift": 1,
        "ZenithCore/Features/PrivacyShield/TrackerBlockingSettings.swift": 1,
        "ZenithCore/Features/Recording/ScreenRecorder.swift": 1,
        "ZenithCore/Features/Recording/ScreenRecordingSettings.swift": 1,
        "ZenithCore/Features/Settings/SettingsStore.swift": 1,
        "ZenithCore/Features/Settings/SettingsWindowController.swift": 1,
        "ZenithCore/Features/Settings/SystemLaunchAtLoginService.swift": 1,
        "ZenithCore/Features/Settings/SystemPermissions.swift": 1,
        "ZenithCore/Features/Snippets/SnippetExpansionService.swift": 1,
        "ZenithCore/Features/Snippets/SnippetLibrary.swift": 2,
        "ZenithCore/Features/Sound/AudioFeedbackManager.swift": 2,
        "ZenithCore/Features/Telemetry/HardwareTelemetryService.swift": 1,
        "ZenithCore/Features/Telemetry/NetworkSpeedMonitor.swift": 1,
        "ZenithCore/Features/Updates/ZenithUpdater.swift": 2,
        "ZenithCore/Features/Vision/VisionEngineService.swift": 1,
        "ZenithCore/Shared/ImageThumbnailService.swift": 1,
        "ZenithFoundation/Diagnostics/ErrorReporter.swift": 1,
        "ZenithUI/Controllers/AnnotationWindowController.swift": 1,
        "ZenithUI/Controllers/CaptureOverlayController.swift": 1,
        "ZenithUI/Controllers/CleaningModeOverlayController.swift": 2,
        "ZenithUI/Controllers/ClipboardPanelController.swift": 1,
        "ZenithUI/Controllers/CommandPaletteController.swift": 1,
        "ZenithUI/Controllers/IslandAppActionCoordinator.swift": 1,
        "ZenithUI/Controllers/IslandPreviewWindowController.swift": 1,
        "ZenithUI/Controllers/IslandQuickLookCoordinator.swift": 1,
        "ZenithUI/Controllers/PinnedImageController.swift": 1,
        "ZenithUI/Controllers/SnippetPanelController.swift": 1,
        "ZenithUI/Controllers/ToastHUDController.swift": 1,
        "ZenithUI/Controllers/WhiteBalanceMatchController.swift": 1,
        "ZenithUI/Controllers/ZenithCommandHubController.swift": 1,
        "ZenithUI/Controllers/ZenithIslandWindowController.swift": 1,
        "ZenithUI/Coordinators/AIAgentsCoordinator.swift": 1,
        "ZenithUI/Coordinators/IslandWidgetsCoordinator.swift": 1,
        "ZenithUI/Coordinators/ScreenOCRCoordinator.swift": 1,
        "ZenithUI/PrivacyShield/PrivacyShieldController.swift": 1,
        "ZenithUI/Recording/RecordingResultWindowController.swift": 1,
        "ZenithUI/Recording/ScreenRecordingCoordinator.swift": 1,
        "ZenithUI/Recording/ScrollingCaptureCoordinator.swift": 1,
        "ZenithUI/ViewModels/PrivacyTabViewModel.swift": 1,
        "ZenithUI/Views/Island/IslandDock.swift": 2,
        "ZenithUI/Views/Island/IslandKeepAwakePrompt.swift": 1,
        "ZenithUI/Views/PhotoCleaner/PhotoCleanerWindowController.swift": 1,
        "ZenithUI/Views/Settings/GettingStartedView.swift": 1
    ]

    /// Error enums that do not conform to `ZenithError`: only these two features may have one.
    static let plainErrorEnums: [String: Int] = [
        "ZenithCore/Features/PhotoCleaner/PhotoInterfaces.swift": 1,
        "ZenithCore/Features/PhotoCleaner/PhotoScanCoordinator.swift": 1,
        "ZenithCore/Features/PhotoCleaner/SQLitePhotoIndex.swift": 1,
        "ZenithCore/Features/Vision/VisionEngineError.swift": 1
    ]
}
