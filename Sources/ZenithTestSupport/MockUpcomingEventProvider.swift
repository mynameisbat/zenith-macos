import Foundation
import Synchronization
import ZenithCore

/// Calendar events for tests and screenshots: never touches the user's calendars or asks for access.
public final class MockUpcomingEventProvider: UpcomingEventProviding {
    private struct State {
        var access: CalendarAccessState
        var events: [UpcomingEvent]
        var requestCount = 0
    }

    private let state: Mutex<State>
    private let grantsOnRequest: Bool

    public init(state: CalendarAccessState = .granted, events: [UpcomingEvent] = [], grantsOnRequest: Bool = true) {
        self.state = Mutex(State(access: state, events: events))
        self.grantsOnRequest = grantsOnRequest
    }

    public var events: [UpcomingEvent] {
        get { state.withLock { $0.events } }
        set { state.withLock { $0.events = newValue } }
    }

    public var requestCount: Int { state.withLock { $0.requestCount } }

    public func accessState() -> CalendarAccessState {
        state.withLock { $0.access }
    }

    public func requestAccess() async -> Bool {
        state.withLock {
            $0.requestCount += 1
            if $0.access == .notDetermined {
                $0.access = grantsOnRequest ? .granted : .denied
            }
            return $0.access == .granted
        }
    }

    public func events(from start: Date, to end: Date) -> [UpcomingEvent] {
        state.withLock {
            guard $0.access == .granted else { return [] }
            return $0.events.filter { $0.end > start && $0.start < end }
        }
    }
}
