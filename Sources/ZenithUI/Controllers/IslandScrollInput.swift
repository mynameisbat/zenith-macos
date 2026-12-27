import AppKit
import ZenithCore

/// What a scroll event says, as the island's swipe gesture reads it.
enum IslandScrollInput {
    /// Distances in the direction the fingers moved, whatever the "natural scrolling" setting is.
    static func sample(
        deltaX: CGFloat, deltaY: CGFloat, phase: NSEvent.Phase, momentumPhase: NSEvent.Phase,
        isPrecise: Bool, isInverted: Bool, timestamp: TimeInterval
    ) -> IslandScrollGesture.Sample {
        let gesturePhase: IslandScrollGesture.Phase
        if !momentumPhase.isEmpty {
            gesturePhase = .momentum
        } else if phase.contains(.began) || phase.contains(.mayBegin) {
            gesturePhase = .began
        } else if phase.contains(.ended) || phase.contains(.cancelled) {
            gesturePhase = .ended
        } else if phase.contains(.changed) {
            gesturePhase = .changed
        } else {
            gesturePhase = .none
        }
        // A wheel reports lines, a trackpad points.
        let scale = isPrecise ? 1.0 : 10.0
        let direction = isInverted ? 1.0 : -1.0
        return IslandScrollGesture.Sample(
            fingersRight: Double(deltaX) * scale * direction,
            fingersDown: Double(deltaY) * scale * direction,
            phase: gesturePhase,
            timestamp: timestamp
        )
    }
}
