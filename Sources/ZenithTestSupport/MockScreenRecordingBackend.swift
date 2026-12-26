import Foundation
import ZenithCore
import Synchronization

/// Records what the recorder asked for, without touching the screen or the microphone.
public final class MockScreenRecordingBackend: ScreenRecordingBackend, Sendable {
    private struct State {
        var requests: [RecordingRequest] = []
        var stopCount = 0
        var cancelCount = 0
        var onUnexpectedStop: (@Sendable (Error) -> Void)?
        var startError: Error?
        var stopError: Error?
        var duration: TimeInterval = 4
        var whileEnding: (@Sendable () async -> Void)?
    }

    private let state = Mutex(State())

    public var startError: Error? {
        get { state.withLock { $0.startError } }
        set { state.withLock { $0.startError = newValue } }
    }
    public var stopError: Error? {
        get { state.withLock { $0.stopError } }
        set { state.withLock { $0.stopError = newValue } }
    }
    public var duration: TimeInterval {
        get { state.withLock { $0.duration } }
        set { state.withLock { $0.duration = newValue } }
    }
    /// Awaited before `stop` and `cancel` return, to hold a recording in the middle of being saved.
    public var whileEnding: (@Sendable () async -> Void)? {
        get { state.withLock { $0.whileEnding } }
        set { state.withLock { $0.whileEnding = newValue } }
    }

    public init() {}

    public var requests: [RecordingRequest] { state.withLock { $0.requests } }
    public var stopCount: Int { state.withLock { $0.stopCount } }
    public var cancelCount: Int { state.withLock { $0.cancelCount } }

    public var onUnexpectedStop: (@Sendable (Error) -> Void)? {
        get { state.withLock { $0.onUnexpectedStop } }
        set { state.withLock { $0.onUnexpectedStop = newValue } }
    }

    public func start(_ request: RecordingRequest) async throws {
        state.withLock { $0.requests.append(request) }
        if let startError { throw startError }
    }

    public func stop() async throws -> RecordingResult {
        let url: URL? = state.withLock {
            $0.stopCount += 1
            return $0.requests.last?.outputURL
        }
        await whileEnding?()
        if let stopError { throw stopError }
        guard let url else { throw ScreenRecordingError.notRecording }
        return RecordingResult(url: url, duration: duration)
    }

    public func cancel() async {
        state.withLock { $0.cancelCount += 1 }
        await whileEnding?()
    }

    /// Pretends the stream ended by itself (the recorded window closed).
    public func simulateUnexpectedStop() {
        onUnexpectedStop?(ScreenRecordingError.streamFailed("window closed"))
    }
}

/// A microphone permission with a fixed answer that counts the prompts.
public final class MockMicrophoneAuthorizer: MicrophoneAuthorizing, Sendable {
    private struct State {
        var access: MicrophoneAccess
        var requestCount = 0
    }

    private let state: Mutex<State>
    private let grantsWhenAsked: Bool

    public init(access: MicrophoneAccess, grantsWhenAsked: Bool = true) {
        self.state = Mutex(State(access: access))
        self.grantsWhenAsked = grantsWhenAsked
    }

    public var requestCount: Int { state.withLock { $0.requestCount } }

    public func currentAccess() -> MicrophoneAccess { state.withLock { $0.access } }

    public func requestAccess() async -> Bool {
        state.withLock {
            $0.requestCount += 1
            $0.access = grantsWhenAsked ? .granted : .denied
        }
        return grantsWhenAsked
    }
}
