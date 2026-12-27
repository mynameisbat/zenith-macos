/// What of the island the pointer can touch. Pure: the window controller turns a region into a rectangle.
enum IslandHitPolicy {
    enum Region: Equatable {
        case expanded, alert, compactActivity, idle
    }

    /// Clicks should NEVER be intercepted or swallowed when the island is idle or displaying a transient alert.
    /// Transient alerts and idle indicators are purely visual HUDs and must pass 100% of mouse clicks directly through
    /// to underlying applications (Safari tabs, Finder, window titlebars, etc.). Only allow hit testing when the island
    /// is actively expanded, has no active alert, AND is hovered (or drop targeted).
    static func takesClicks(isExpanded: Bool, hasActiveAlert: Bool, isHovered: Bool, isDropTargeted: Bool) -> Bool {
        isExpanded && !hasActiveAlert && (isHovered || isDropTargeted)
    }

    /// The island as it is drawn now: what the pointer can hover, click and swipe.
    static func drawnRegion(
        isExpanded: Bool, isDropTargeted: Bool, hasActiveAlert: Bool, hasCompactActivity: Bool
    ) -> Region {
        if isExpanded || isDropTargeted { return .expanded }
        if hasActiveAlert { return .alert }
        return hasCompactActivity ? .compactActivity : .idle
    }

    /// Transient alerts must never expand the drop shelf on hover.
    static func hoverRegion(isExpanded: Bool, isDropTargeted: Bool, hasCompactActivity: Bool) -> Region {
        if isExpanded || isDropTargeted { return .expanded }
        return hasCompactActivity ? .compactActivity : .idle
    }

    /// Files dragged onto the notch or the alert capsule can stage.
    static func dragRegion(isExpanded: Bool, isDropTargeted: Bool, hasActiveAlert: Bool) -> Region {
        if isExpanded || isDropTargeted { return .expanded }
        return hasActiveAlert ? .alert : .idle
    }
}
