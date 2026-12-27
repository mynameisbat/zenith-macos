import Foundation
import ZenithCore
import Synchronization

/// Headless test mock for permissions checks, enabling deterministic testing of onboarding flows.
public final class MockPermissionsService: PermissionsServiceProtocol, Sendable {
    private struct State {
        var screenRecordingGranted: Bool
        var accessibilityGranted: Bool
        var calendarState: CalendarAccessState = .notDetermined
        var microphoneState: MicrophoneAccess = .notDetermined
        var requestScreenRecordingCallCount = 0
        var requestAccessibilityCallCount = 0
        var openScreenRecordingSettingsCallCount = 0
        var openAccessibilitySettingsCallCount = 0
    }

    private let state: Mutex<State>

    public var screenRecordingGranted: Bool {
        get { state.withLock { $0.screenRecordingGranted } }
        set { state.withLock { $0.screenRecordingGranted = newValue } }
    }
    public var accessibilityGranted: Bool {
        get { state.withLock { $0.accessibilityGranted } }
        set { state.withLock { $0.accessibilityGranted = newValue } }
    }
    public var calendarState: CalendarAccessState {
        get { state.withLock { $0.calendarState } }
        set { state.withLock { $0.calendarState = newValue } }
    }
    public var microphoneState: MicrophoneAccess {
        get { state.withLock { $0.microphoneState } }
        set { state.withLock { $0.microphoneState = newValue } }
    }
    public var requestScreenRecordingCallCount: Int { state.withLock { $0.requestScreenRecordingCallCount } }
    public var requestAccessibilityCallCount: Int { state.withLock { $0.requestAccessibilityCallCount } }
    public var openScreenRecordingSettingsCallCount: Int { state.withLock { $0.openScreenRecordingSettingsCallCount } }
    public var openAccessibilitySettingsCallCount: Int { state.withLock { $0.openAccessibilitySettingsCallCount } }

    public init(screenRecordingGranted: Bool = false, accessibilityGranted: Bool = false) {
        self.state = Mutex(State(screenRecordingGranted: screenRecordingGranted, accessibilityGranted: accessibilityGranted))
    }

    public func checkScreenRecordingPermission() -> Bool { screenRecordingGranted }

    public func checkAccessibilityPermission() -> Bool { accessibilityGranted }

    public func calendarAccess() -> CalendarAccessState { calendarState }

    public func microphoneAccess() -> MicrophoneAccess { microphoneState }

    public func requestScreenRecordingPermission() -> Bool {
        state.withLock {
            $0.requestScreenRecordingCallCount += 1
            return $0.screenRecordingGranted
        }
    }

    public func requestAccessibilityPermission() -> Bool {
        state.withLock {
            $0.requestAccessibilityCallCount += 1
            return $0.accessibilityGranted
        }
    }

    public func openScreenRecordingSettings() -> Bool {
        state.withLock { $0.openScreenRecordingSettingsCallCount += 1 }
        return true
    }

    public func openAccessibilitySettings() -> Bool {
        state.withLock { $0.openAccessibilitySettingsCallCount += 1 }
        return true
    }

    public func reset() {
        // The microphone answer is not reset.
        state.withLock {
            var fresh = State(screenRecordingGranted: false, accessibilityGranted: false)
            fresh.microphoneState = $0.microphoneState
            $0 = fresh
        }
    }
}
