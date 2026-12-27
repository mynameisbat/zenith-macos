import AppKit

/// `swift run` / `.build/debug/Zenith` has no app bundle, so macOS gives the process the icon of the folder it runs
/// from, and the Settings sidebar showed a folder. Use the icon `bundle_app.sh` puts in the bundle, from the repository.
@MainActor
enum RepositoryIcon {
    static func useOutsideBundle(sourceFile: String = #filePath) {
        guard Bundle.main.bundleURL.pathExtension != "app" else { return }
        let root = URL(fileURLWithPath: sourceFile).deletingLastPathComponent()  // Sources/ZenithUI/AppLifecycle
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidates = [root.appendingPathComponent("AppIcon.icns").path,
                          FileManager.default.currentDirectoryPath + "/AppIcon.icns"]
        if let icon = candidates.lazy.compactMap({ NSImage(contentsOfFile: $0) }).first {
            NSApp.applicationIconImage = icon
        }
    }
}
