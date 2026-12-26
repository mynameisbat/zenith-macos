import AppKit
import ZenithCore

/// Runs the destructive per-app actions offered by the island shelf's context menu.
///
/// Each action says what it is about to do and waits for a yes, does the slow file work off the main thread,
/// and reports the outcome. One action runs at a time.
@MainActor
public final class IslandAppActionCoordinator {
    public static let shared = IslandAppActionCoordinator()

    private var isBusy = false

    private init() {}

    /// Moves an app and its leftovers to the Trash after the user confirms what will be removed.
    public func confirmAndUninstall(appAt url: URL, onFinished: @escaping @MainActor () -> Void) {
        guard !isBusy else { return }
        isBusy = true

        Task {
            defer { isBusy = false }

            let path = url.path
            let analysis = await Task.detached(priority: .userInitiated) {
                AppUninstallerService.shared.shelfUninstallPlan(atPath: path)
            }.value
            let plan: AppUninstallPlan
            switch analysis {
            case .success(let found):
                plan = found
            case .failure(.listUnreadable):
                ZenithToolActions.openSettings(on: .cleaner)    // which says what is wrong with the list, and where it is
                return
            case .failure(let refusal):
                let name = url.deletingPathExtension().lastPathComponent
                ToastHUDController.shared.show(
                    verbatim: AppUninstallerModel.message(for: refusal, name: name),
                    icon: "exclamationmark.triangle"
                )
                return
            }

            let name = plan.app.displayName
            let leftoverCount = plan.leftovers.count
            let size = SystemCleanerService.formatBytes(plan.totalReclaimableBytes)
            let related: String
            switch leftoverCount {
            case 0: related = String(localized: "no related files")
            case 1: related = String(localized: "1 related item")
            default: related = String(localized: "\(leftoverCount) related items")
            }
            var message = String(localized: "\(name) and \(related) (\(size) in total) will be moved to the Trash. You can restore them from there.")
            if leftoverCount > 0 { message += "\n\n" + plan.relatedItemsList }
            guard DestructiveConfirmation.confirm(
                verbatimTitle: String(localized: "Uninstall \(name)?"),
                message: message,
                destructiveTitle: String(localized: "Move to Trash")
            ) else { return }

            // Detached: the moves to the Trash are blocking file work that must not run on the main actor.
            let outcome = await Task.detached(priority: .userInitiated) { () async -> Result<Int64, any Error> in
                do {
                    return .success(try await AppUninstallerService.shared.uninstall(plan: plan, moveToTrash: true))
                } catch {
                    return .failure(error)
                }
            }.value

            switch outcome {
            case .success(let freed):
                ToastHUDController.shared.show(
                    message: "Uninstalled \(name)",
                    icon: "trash.fill",
                    subtitle: String(localized: "Freed \(SystemCleanerService.formatBytes(freed)) · in the Trash")
                )
                onFinished()
            case .failure(let error):
                ToastHUDController.shared.show(message: "Uninstall error", icon: "exclamationmark.triangle", subtitle: error.localizedDescription)
            }
        }
    }

    /// Strips the Intel code from a universal app after the user confirms the side effects.
    public func confirmAndSlim(appAt url: URL) {
        guard !isBusy else { return }
        isBusy = true

        Task {
            defer { isBusy = false }

            let path = url.path
            let scanned = await Task.detached(priority: .userInitiated) {
                BinarySlimmerService.shared.scanApp(atPath: path)
            }.value
            guard let plan = scanned else {
                ToastHUDController.shared.show(message: "Already native Apple Silicon binary", icon: "checkmark.seal")
                return
            }

            let name = plan.appName
            switch BinarySlimmerService.shared.listRefusal(for: plan) {
            case nil:
                break
            case .listUnreadable:
                ZenithToolActions.openSettings(on: .cleaner)
                return
            case let refusal?:
                ToastHUDController.shared.show(verbatim: refusal.localizedDescription, icon: "exclamationmark.triangle")
                return
            }
            guard DestructiveConfirmation.confirm(
                title: "Remove Intel code from \(name)?",
                message: "This saves about \(SystemCleanerService.formatBytes(plan.reclaimableIntelBytes)) but changes the app: it is re-signed on this Mac, so its developer signature is lost and automatic updates may stop working. The original app is moved to the Trash, and nothing is changed if anything goes wrong. Quit \(name) first.",
                destructiveTitle: "Slim App"
            ) else { return }

            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try BinarySlimmerService.shared.slimApp(plan: plan) }
            }.value

            switch outcome {
            case .success(let saved):
                ToastHUDController.shared.show(
                    message: "Slimmed \(name)",
                    icon: "scissors",
                    subtitle: String(localized: "Saved \(SystemCleanerService.formatBytes(saved)) · original in the Trash")
                )
            case .failure(let error):
                ToastHUDController.shared.show(message: "Slimming error", icon: "exclamationmark.triangle", subtitle: error.localizedDescription)
            }
        }
    }
}
