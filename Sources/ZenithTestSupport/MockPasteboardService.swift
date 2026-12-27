import Foundation
import CoreGraphics
import Synchronization
import ZenithCore

/// Thread-safe in-memory pasteboard mock for headless testing.
public final class MockPasteboardService: PasteboardServiceProtocol, Sendable {
    private struct State {
        var items: [ClipboardItem]
        var copiedItems: [ClipboardItem] = []
        var copiedImages: [CGImage] = []
        var isMonitoring = false
        var onChangeHandler: (@Sendable (ClipboardItem) -> Void)?
        var changeCount: Int
    }

    private let state: Mutex<State>

    public init(initialItems: [ClipboardItem] = []) {
        self.state = Mutex(State(items: initialItems, changeCount: initialItems.count))
    }

    public var items: [ClipboardItem] { state.withLock { $0.items } }

    public var copiedItems: [ClipboardItem] { state.withLock { $0.copiedItems } }

    public var copiedImages: [CGImage] { state.withLock { $0.copiedImages } }

    public var isMonitoring: Bool { state.withLock { $0.isMonitoring } }

    public var changeCount: Int { state.withLock { $0.changeCount } }

    public func startMonitoring(onChange: @escaping @Sendable (ClipboardItem) -> Void) {
        state.withLock {
            $0.isMonitoring = true
            $0.onChangeHandler = onChange
        }
    }

    public func stopMonitoring() {
        state.withLock {
            $0.isMonitoring = false
            $0.onChangeHandler = nil
        }
    }

    public func copyItemToPasteboard(_ item: ClipboardItem) {
        let handler = state.withLock {
            $0.changeCount += 1
            $0.copiedItems.append(item)
            $0.items.insert(item, at: 0)
            return $0.isMonitoring ? $0.onChangeHandler : nil
        }
        handler?(item)
    }

    public func writeImageToPasteboard(_ image: CGImage) {
        state.withLock {
            $0.changeCount += 1
            $0.copiedImages.append(image)
        }
    }

    public func clear() {
        state.withLock {
            $0.changeCount += 1
            $0.items.removeAll()
        }
    }

    /// Simulates an external application copying content to the macOS pasteboard.
    public func simulateExternalCopy(_ item: ClipboardItem) {
        let handler = state.withLock {
            $0.changeCount += 1
            $0.items.insert(item, at: 0)
            return $0.isMonitoring ? $0.onChangeHandler : nil
        }
        handler?(item)
    }

    /// Resets all mock recording state.
    public func reset() {
        state.withLock { $0 = State(items: [], changeCount: 0) }
    }
}
