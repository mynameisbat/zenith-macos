import Foundation

/// The pointer poll's repeating timer: one at a time, replaced only when the interval changes, and none at all while
/// suspended (nobody can see the screen).
@MainActor
public final class IslandPointerTimer {
    /// Starts a repeating timer and returns what ends it.
    public typealias Start = @MainActor (_ interval: TimeInterval, _ tick: @escaping @MainActor () -> Void) -> @MainActor () -> Void

    private let start: Start
    private var cancel: (@MainActor () -> Void)?
    private var interval: TimeInterval?
    public private(set) var isSuspended = false

    public init(start: @escaping Start) {
        self.start = start
    }

    public func run(every newInterval: TimeInterval, _ tick: @escaping @MainActor () -> Void) {
        guard !isSuspended, interval != newInterval else { return }
        cancel?()
        interval = newInterval
        cancel = start(newInterval, tick)
    }

    public func stop() {
        cancel?()
        cancel = nil
        interval = nil
    }

    public func suspend() {
        stop()
        isSuspended = true
    }

    public func resume() {
        isSuspended = false
    }
}
