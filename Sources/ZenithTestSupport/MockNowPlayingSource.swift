import Foundation
import Synchronization
import ZenithCore

/// A Now Playing feed driven by the test: `deliver` plays the part of the adapter, and `sentKeys` records the
/// playback commands the service handed over.
public final class MockNowPlayingSource: NowPlayingSource {
    private struct State {
        var onMessage: (@Sendable (NowPlayingAdapterMessage) -> Void)?
        var sentKeys: [MediaKey] = []
        var seeks: [TimeInterval] = []
        var acceptsCommands = true
        var isStarted = false
    }

    private let state = Mutex(State())

    public init() {}

    public var sentKeys: [MediaKey] { state.withLock { $0.sentKeys } }
    public var seeks: [TimeInterval] { state.withLock { $0.seeks } }
    public var isStarted: Bool { state.withLock { $0.isStarted } }

    /// False stands in for a watcher that is gone: the command cannot be handed over.
    public var acceptsCommands: Bool {
        get { state.withLock { $0.acceptsCommands } }
        set { state.withLock { $0.acceptsCommands = newValue } }
    }

    public func start(onMessage: @escaping @Sendable (NowPlayingAdapterMessage) -> Void) {
        state.withLock {
            $0.onMessage = onMessage
            $0.isStarted = true
        }
    }

    public func stop() {
        state.withLock {
            $0.onMessage = nil
            $0.isStarted = false
        }
    }

    @discardableResult
    public func send(_ key: MediaKey) -> Bool {
        state.withLock {
            guard $0.acceptsCommands else { return false }
            $0.sentKeys.append(key)
            return true
        }
    }

    @discardableResult
    public func seek(to position: TimeInterval) -> Bool {
        state.withLock {
            guard $0.acceptsCommands else { return false }
            $0.seeks.append(position)
            return true
        }
    }

    public func deliver(_ message: NowPlayingAdapterMessage) {
        let handler = state.withLock { $0.onMessage }
        handler?(message)
    }
}
