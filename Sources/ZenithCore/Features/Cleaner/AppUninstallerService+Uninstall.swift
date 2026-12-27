import Foundation
import ZenithFoundation

extension AppUninstallerService {
    // MARK: - Uninstallation Execution

    /// True while a copy of this app is running from this bundle.
    public func isAppRunning(_ app: InstalledAppInfo) -> Bool {
        runningApps.isRunning(app.bundleIdentifier, app.bundlePath)
    }

    /// Executes the uninstallation plan: asks the app to quit, moves the app to the Trash, unloads its launch agents
    /// and moves the chosen leftovers to the Trash (or removes everything permanently when `moveToTrash` is false).
    ///
    /// - Parameters:
    ///   - selectedLeftovers: The leftovers to remove; `nil` means all of the plan's. Each one is looked up again and
    ///     skipped unless it is still a leftover of this app.
    ///   - includeApp: `false` keeps the app and removes only the leftovers.
    /// - Returns: The bytes removed.
    /// - Throws: Before anything is removed if the app is protected, does not quit, or cannot be moved;
    ///   `UninstallError.someFailed` afterwards if some leftovers stayed behind.
    @discardableResult
    public func uninstall(
        plan: AppUninstallPlan,
        selectedLeftovers: [AppLeftoverItem]? = nil,
        includeApp: Bool = true,
        moveToTrash: Bool = true
    ) async throws -> Int64 {
        let app = plan.app
        // Safety guard: Reject protected system or Apple apps
        if isSystemPath(app.bundlePath) || isProtectedAppleBundle(app.bundleIdentifier) {
            throw UninstallError.protectedSystemApplication
        }
        if isZenith(bundleIdentifier: app.bundleIdentifier, path: app.bundlePath) {
            throw UninstallError.cannotUninstallZenith
        }
        if let problem = whitelist.problem { throw UninstallError.listUnreadable(problem) }
        guard !whitelist.protectsApp(at: app.bundlePath, identifier: app.bundleIdentifier) else {
            throw UninstallError.onList(app.displayName)
        }

        // 1. An open app keeps writing to the very files that are about to go: it has to quit first.
        try await quitIfRunning(app)

        var totalFreed: Int64 = 0
        var removedCount = 0

        // 2. The app itself. If macOS refuses, stop here with everything else still in place.
        if includeApp, fileManager.fileExists(atPath: app.bundlePath) {
            try removeFile(atPath: app.bundlePath, moveToTrash: moveToTrash)
            totalFreed += app.appSizeBytes
            removedCount += 1
        }

        // 3. Leftovers: only what a fresh look still ties to this app.
        let stillLeftovers = Set(leftoverCandidates(for: app, home: homeDirectory).map { ($0.path as NSString).standardizingPath })
        let chosen = (selectedLeftovers ?? plan.leftovers).filter {
            stillLeftovers.contains(($0.path as NSString).standardizingPath)
        }
        for item in chosen where item.kind == .launchAgents {
            unloadLaunchAgent(atPath: item.path)
        }

        var failures: [(name: String, reason: String)] = []
        for item in chosen {
            do {
                try removeFile(atPath: item.path, moveToTrash: moveToTrash)
                totalFreed += item.sizeBytes
                removedCount += 1
            } catch {
                failures.append((name: item.name, reason: error.localizedDescription))
            }
        }

        if removedCount > 0 {
            recordHistory("App Uninstallation (\(app.displayName))", totalFreed, removedCount)
        }
        if let first = failures.first {
            throw UninstallError.someFailed(names: failures.map(\.name), firstReason: first.reason)
        }
        return totalFreed
    }

    /// Asks an open app to quit and waits for it. Throws, with nothing removed, if it is still open afterwards
    /// (it may be asking about unsaved documents).
    /// The wait is a `Task.sleep`, so it holds no thread while the app saves and quits.
    private func quitIfRunning(_ app: InstalledAppInfo) async throws {
        guard runningApps.isRunning(app.bundleIdentifier, app.bundlePath) else { return }
        runningApps.requestQuit(app.bundleIdentifier, app.bundlePath)
        let deadline = Date().addingTimeInterval(quitTimeout)
        while runningApps.isRunning(app.bundleIdentifier, app.bundlePath) {
            guard Date() < deadline else { throw UninstallError.appStillRunning(app.displayName) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: - File Removal (Clean Code F3, G30)

    private func removeFile(atPath path: String, moveToTrash: Bool) throws {
        let url = URL(fileURLWithPath: path)
        if moveToTrash {
            try trashMover.move(url)
        } else {
            try fileManager.removeItem(at: url)
        }
    }

    private func unloadLaunchAgent(atPath path: String) {
        _ = runCommand("/bin/launchctl", ["bootout", "gui/\(getuid())", path])
    }
}
