import Foundation

// MARK: - Memory Limits

/// Bounds on how much memory the clipboard history may hold. The item count alone is not a bound:
/// 500 screenshots or large copies would otherwise be kept in RAM.
public enum ClipboardLimits {
    /// Largest single item kept in history. Bigger copies still reach the system pasteboard, just not this history.
    public static let maxItemBytes = 25 * 1024 * 1024
    /// Total size of the history; the oldest unpinned items are dropped first when it is exceeded.
    public static let maxTotalBytes = 256 * 1024 * 1024
}
