import CoreGraphics
import Foundation

/// Decides when the island needs to see every mouse and scroll event.
///
/// A global event monitor makes the window server send this process each event the user produces anywhere, which
/// cost 4–10% of a core whenever the pointer moved or something scrolled. The island only cares while the pointer
/// is near it, so the pointer's position is read on a slow timer instead (no events involved) and the monitors are
/// installed only while it is inside `zone` or the island is already taking mouse events.
public struct IslandPointerWatch: Sendable {
    /// How often the position is read while the pointer is moving. Also the longest a hover can start late.
    public static let movingInterval: TimeInterval = 0.1
    /// How often it is read once the pointer has rested for `restAfter`.
    public static let restingInterval: TimeInterval = 0.5
    public static let restAfter: TimeInterval = 2
    /// How far around the island's panel the monitors are already on, so a pointer resting close by is followed
    /// event by event and not at the resting rate.
    public static let zoneMargin: CGFloat = 80

    public struct Decision: Equatable, Sendable {
        /// Install the global mouse and scroll monitors (true) or remove them (false).
        public var wantsEventMonitors: Bool
        /// The pointer is somewhere else than at the last reading.
        public var moved: Bool
        /// When to read the position again.
        public var nextInterval: TimeInterval
    }

    private var lastLocation: CGPoint?
    private var lastMoveTime: TimeInterval?

    public init() {}

    public static func zone(around panelFrame: CGRect) -> CGRect {
        panelFrame.insetBy(dx: -zoneMargin, dy: -zoneMargin)
    }

    /// - Parameters:
    ///   - zone: where the monitors must be on, in screen coordinates.
    ///   - isEngaged: the island is taking mouse events (hovered, open, a preview showing), wherever the pointer is.
    ///   - isHidden: the island is out of the way of a full-screen app. The pointer is then read at the resting rate
    ///     and no monitors are wanted: all it can do is notice that the app has gone.
    ///   - now: a monotonic time in seconds.
    public mutating func sample(
        location: CGPoint, zone: CGRect, isEngaged: Bool, isHidden: Bool = false, now: TimeInterval
    ) -> Decision {
        let moved = lastLocation != location
        lastLocation = location
        if moved || lastMoveTime == nil { lastMoveTime = now }
        let resting = now - (lastMoveTime ?? now) >= Self.restAfter
        return Decision(
            wantsEventMonitors: !isHidden && (isEngaged || zone.contains(location)),
            moved: moved,
            nextInterval: resting || isHidden ? Self.restingInterval : Self.movingInterval
        )
    }
}

/// Tells a drag that carries something (a file from Finder, text, a picture) from a plain press or a window being
/// moved, from what the pointer poll can see without any event: the mouse buttons and the drag pasteboard.
///
/// A drag session writes the drag pasteboard when it starts, so its change count differs from the one seen while the
/// buttons were last up; moving a window or selecting text writes nothing there. The island needs this because a drag
/// from another app brings no `mouseEntered`, and hover state left behind by an earlier close (the island shut while
/// the pointer was on it, and the pointer left between two polls) must not keep a dragged file from opening it.
public struct IslandFileDragWatch: Sendable {
    private var changeCountAtRest: Int?
    private var buttonsWereDown = false

    public init() {}

    /// - Parameters:
    ///   - buttonsDown: a mouse button is held (`NSEvent.pressedMouseButtons != 0`).
    ///   - readChangeCount: the drag pasteboard's change count; read only when the buttons are released, the first
    ///     time, and while they are held, so an idle pointer costs nothing.
    /// - Returns: whether a drag carrying something is in progress.
    public mutating func sample(buttonsDown: Bool, readChangeCount: () -> Int) -> Bool {
        guard buttonsDown else {
            if buttonsWereDown || changeCountAtRest == nil { changeCountAtRest = readChangeCount() }
            buttonsWereDown = false
            return false
        }
        buttonsWereDown = true
        // Held since before the first sample: nothing to compare with, so not a drag of ours to judge.
        guard let atRest = changeCountAtRest else { return false }
        return readChangeCount() != atRest
    }
}
