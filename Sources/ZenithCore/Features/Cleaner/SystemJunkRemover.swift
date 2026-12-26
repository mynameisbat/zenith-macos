import Foundation
import Darwin
import ZenithFoundation

/// Deletes the items of a clean, each only after `DeletionGate` has let it through.
enum SystemJunkRemover {
    /// Takes a while for large folders, so not for the main thread.
    /// - Returns: The bytes freed, and the names of the items that stayed, in full or in part.
    static func remove(
        _ itemsToDelete: [JunkItem],
        home homeOverride: String?,
        whitelist: CleanerWhitelistService,
        gate: DeletionGate = DeletionGate()
    ) -> (freed: Int64, failed: [String]) {
        let fm = FileManager.default
        var bytesFreed: Int64 = 0
        var failed: [String] = []
        let home = homeOverride ?? fm.homeDirectoryForCurrentUser.path

        for item in itemsToDelete {
            let stdURL = URL(fileURLWithPath: item.path).standardizedFileURL
            let candidatePath = stdURL.path

            // Path validation before deletion (CRIT-02, CRIT-03, HIGH-10)
            guard gate.isPathSafeForDeletion(candidatePath, home: home, whitelist: whitelist) else {
                ZenithLog.logger(.cleaner).error("Blocked deletion of unsafe or protected path: \(candidatePath, privacy: .private)")
                failed.append(item.name)
                continue
            }

            var statBuf = stat()
            let lstatSymlink = (lstat(candidatePath, &statBuf) == 0) && ((statBuf.st_mode & S_IFMT) == S_IFLNK)
            let resourceSymlink = (try? stdURL.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
            let isSymlink = lstatSymlink || resourceSymlink

            // If candidate is a symbolic link, call unlink() or removeItem(atPath:) directly
            // on the link without traversing into the destination directory (CRIT-03)
            if isSymlink {
                if unlink(candidatePath) == 0 {
                    bytesFreed += item.size
                } else {
                    do {
                        try fm.removeItem(atPath: candidatePath)
                        bytesFreed += item.size
                    } catch {
                        ErrorReporter.shared.report(error, operation: "unlink symlink", category: .cleaner, presentation: .logOnly)
                        failed.append(item.name)
                    }
                }
                continue
            }

            if fm.fileExists(atPath: candidatePath) {
                do {
                    try removeItemMakingWritable(atPath: candidatePath, fileManager: fm)
                    bytesFreed += item.size
                } catch {
                    ErrorReporter.shared.report(error, operation: "remove junk item", category: .cleaner, presentation: .logOnly)
                    // Part of it may have gone before the failure: count what is really gone, not nothing. If
                    // only an empty folder is left (its parent refuses the last step), the space is freed and
                    // there is nothing to report.
                    let remaining = fm.fileExists(atPath: candidatePath) ? SystemJunkScanner.calculateSize(of: candidatePath, fileManager: fm) : 0
                    bytesFreed += max(0, item.size - remaining)
                    if remaining > 0 { failed.append(item.name) }
                }
            }
        }
        return (bytesFreed, failed)
    }

    // MARK: - Removal

    /// Removes a file or folder. A tree some tool made read-only (Go's module cache is read-only on purpose) cannot be
    /// emptied while its folders refuse writes, so on a refusal the folders inside it, and only those, get owner write
    /// permission and the removal is tried once more. Symbolic links are never followed or changed.
    /// The caller has already checked the path with `DeletionGate`.
    static func removeItemMakingWritable(atPath path: String, fileManager: FileManager = .default) throws {
        do {
            try fileManager.removeItem(atPath: path)
        } catch {
            makeDirectoriesWritable(atPath: path, fileManager: fileManager)
            try fileManager.removeItem(atPath: path)
        }
    }

    private static func makeDirectoriesWritable(atPath root: String, fileManager: FileManager) {
        var pending = [root]
        while let current = pending.popLast() {
            var info = stat()
            guard lstat(current, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { continue }
            let mode = info.st_mode & 0o7777
            if mode & 0o700 != 0o700 { _ = chmod(current, mode | 0o700) }
            guard let names = try? fileManager.contentsOfDirectory(atPath: current) else { continue }
            pending.append(contentsOf: names.map { current + "/" + $0 })
        }
    }
}
