import CoreGraphics
import Foundation
import Synchronization
import ZenithCore

/// Remembers the keys it was asked to press, and presses none.
public final class RecordingSnippetKeyPoster: SnippetKeyPosting, Sendable {
    private let recorded = Mutex<[CGKeyCode]>([])

    public init() {}

    public var pressedKeys: [CGKeyCode] { recorded.withLock { $0 } }

    public func press(keyCode: CGKeyCode) {
        recorded.withLock { $0.append(keyCode) }
    }
}
