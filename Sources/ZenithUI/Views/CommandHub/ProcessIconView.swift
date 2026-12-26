import SwiftUI
import AppKit
import ZenithCore

// MARK: - Process Icon

/// The icon of a running process: its app's icon when it has one (helpers use their app's), otherwise a symbol tile.
struct ProcessIconView: View {
    let process: ProcessTelemetry
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let icon = ProcessIconProvider.icon(for: process) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ZenithIconTile(systemName: ProcessIconProvider.symbol(for: process.name), tint: Color(nsColor: .systemGray), size: size * 0.92)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Looks up app icons for running processes, with a small cache so the 2.5 s refresh does not hit Launch Services.
@MainActor
enum ProcessIconProvider {
    /// The screenshot renderer sets this so its made-up processes never show the icon of a real app that happens to
    /// have the same PID on the machine drawing them.
    static var symbolsOnly = false

    private static var cache: [String: NSImage] = [:]

    static func icon(for process: ProcessTelemetry) -> NSImage? {
        guard !symbolsOnly else { return nil }
        let key = "\(process.pid):\(process.name)"
        if let cached = cache[key] { return cached }

        var icon: NSImage?
        if let app = NSRunningApplication(processIdentifier: pid_t(process.pid)), app.bundleURL != nil {
            icon = app.icon
        } else if let bundle = process.appBundlePath, FileManager.default.fileExists(atPath: bundle) {
            icon = NSWorkspace.shared.icon(forFile: bundle)
        }
        guard let icon else { return nil }
        if cache.count > 64 { cache.removeAll() }
        cache[key] = icon
        return icon
    }

    static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("chrome") || lower.contains("safari") || lower.contains("firefox") || lower.contains("browser") {
            return "globe"
        }
        if lower.contains("code") || lower.contains("xcode") || lower.contains("rider") || lower.contains("terminal") {
            return "chevron.left.forwardslash.chevron.right"
        }
        if lower.contains("video") || lower.contains("movie") {
            return "film"
        }
        if lower.contains("design") || lower.contains("photo") {
            return "paintbrush"
        }
        if lower.contains("chat") || lower.contains("message") {
            return "bubble.left.and.bubble.right"
        }
        if lower.contains("note") {
            return "note.text"
        }
        return "gearshape.2"
    }
}
