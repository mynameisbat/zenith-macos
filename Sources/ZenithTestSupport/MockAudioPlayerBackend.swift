import Foundation
import Synchronization
import ZenithCore

/// Thread-safe in-memory mock player backend for fast headless unit tests.
public final class MockAudioPlayerBackend: AudioPlayerBackendProtocol, Sendable {
    private struct State {
        var playedSounds: [String] = []
        var playRequestCount = 0
        var lastVolume: Float?
        var stopAllCount = 0
    }

    private let state = Mutex(State())

    public init() {}

    public var playedSounds: [String] { state.withLock { $0.playedSounds } }

    public var playRequestCount: Int { state.withLock { $0.playRequestCount } }

    public var lastPlayedSound: String? { state.withLock { $0.playedSounds.last } }

    public var lastVolume: Float? { state.withLock { $0.lastVolume } }

    public var stopAllCount: Int { state.withLock { $0.stopAllCount } }

    @discardableResult
    public func playSound(named name: String, volume: Float) -> Bool {
        state.withLock {
            $0.playedSounds.append(name)
            $0.playRequestCount += 1
            $0.lastVolume = volume
        }
        return true
    }

    public func stopAll() {
        state.withLock { $0.stopAllCount += 1 }
    }

    public func reset() {
        state.withLock { $0 = State() }
    }
}
