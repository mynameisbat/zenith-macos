import Foundation
import ZenithCore
import Synchronization

/// Remembers what it was asked to open, without opening anything.
public final class RecordingSettingsOpener: SystemSettingsOpening, Sendable {
    private let recorded = Mutex<[URL]>([])

    public init() {}

    public var openedURLs: [URL] { recorded.withLock { $0 } }

    public func open(_ url: URL) -> Bool {
        recorded.withLock { $0.append(url) }
        return true
    }
}
