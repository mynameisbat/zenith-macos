import Foundation
import Synchronization
import ZenithCore

/// Mock sound service that records audio events and verifies mute suppression.
public final class MockSoundService: SoundServiceProtocol, Sendable {
    private struct State {
        var isMuted: Bool
        var playedSounds: [SoundType] = []
        var newCopySoundCount = 0
        var pasteSoundCount = 0
        var shutterSoundCount = 0
    }

    private let state: Mutex<State>

    public init(isMuted: Bool = false) {
        self.state = Mutex(State(isMuted: isMuted))
    }

    public var isMuted: Bool {
        get { state.withLock { $0.isMuted } }
        set { state.withLock { $0.isMuted = newValue } }
    }

    public var playedSounds: [SoundType] { state.withLock { $0.playedSounds } }

    public var newCopySoundCount: Int { state.withLock { $0.newCopySoundCount } }

    public var pasteSoundCount: Int { state.withLock { $0.pasteSoundCount } }

    public var shutterSoundCount: Int { state.withLock { $0.shutterSoundCount } }

    public func playNewCopySound() {
        state.withLock {
            guard !$0.isMuted else { return }
            $0.newCopySoundCount += 1
            $0.playedSounds.append(.newCopy)
        }
    }

    public func playPasteSound() {
        state.withLock {
            guard !$0.isMuted else { return }
            $0.pasteSoundCount += 1
            $0.playedSounds.append(.paste)
        }
    }

    public func playShutterSound() {
        state.withLock {
            guard !$0.isMuted else { return }
            $0.shutterSoundCount += 1
            $0.playedSounds.append(.shutter)
        }
    }

    public func reset() {
        state.withLock { $0 = State(isMuted: $0.isMuted) }
    }
}
