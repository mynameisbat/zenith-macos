import Foundation

/// What the selector is choosing for.
public enum CaptureSelectionPurpose: Equatable, Sendable {
    case screenshot
    /// The bar at the bottom picks Entire Screen, Window (click one) or Selection (drag); Return is the whole screen.
    case recording
    /// Drag for an area.
    case scrolling

    /// Whether the selector shows the loupe, which needs a picture of every display. A recording never shows it.
    public var needsLoupe: Bool {
        self != .recording
    }
}
