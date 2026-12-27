import Foundation

/// Whether Zenith can look inside a folder. macOS 27 refuses other apps' data without a prompt, and an enumerator
/// that is refused just yields nothing: the folder then measures as empty and looks untouched.
public enum FolderAccess {
    /// False when macOS refuses to list `url` or any folder inside it. A file, or a missing path, is not refused.
    public static func isFullyReadable(_ url: URL, fileManager: FileManager = .default) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else { return true }
        var refused = false
        let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: nil, options: []) { _, error in
            if TrashMover.isPermissionRefusal(error) {
                refused = true
                return false
            }
            return true
        }
        while !refused, enumerator?.nextObject() != nil {}
        return !refused
    }
}
