import AppKit
import Testing
import ZenithCore
@testable import ZenithUI

@Suite("IslandPointerPolicyTests")
struct IslandPointerPolicyTests {
    @Test("Clicks are taken only by an open island that is hovered or dropped on, with no alert")
    func clicks() {
        var taking: [[Bool]] = []
        for bits in 0..<16 {
            let flags = (0..<4).map { bits & (1 << $0) != 0 }
            if IslandHitPolicy.takesClicks(
                isExpanded: flags[0], hasActiveAlert: flags[1], isHovered: flags[2], isDropTargeted: flags[3]
            ) {
                taking.append(flags)
            }
        }
        #expect(taking == [
            [true, false, true, false], [true, false, false, true], [true, false, true, true]
        ])
    }

    @Test("What can be hovered, clicked and dropped on in each state of the island")
    func regions() {
        typealias Case = (expanded: Bool, drop: Bool, alert: Bool, activity: Bool,
                          drawn: IslandHitPolicy.Region, hover: IslandHitPolicy.Region, drag: IslandHitPolicy.Region)
        let cases: [Case] = [
            (false, false, false, false, .idle, .idle, .idle),
            (false, false, false, true, .compactActivity, .compactActivity, .idle),
            // An alert is never a hover target; a file may still be dropped on it.
            (false, false, true, false, .alert, .idle, .alert),
            (false, false, true, true, .alert, .compactActivity, .alert),
            (true, false, true, true, .expanded, .expanded, .expanded),
            (false, true, false, false, .expanded, .expanded, .expanded)
        ]
        for c in cases {
            #expect(IslandHitPolicy.drawnRegion(
                isExpanded: c.expanded, isDropTargeted: c.drop, hasActiveAlert: c.alert, hasCompactActivity: c.activity
            ) == c.drawn)
            #expect(IslandHitPolicy.hoverRegion(
                isExpanded: c.expanded, isDropTargeted: c.drop, hasCompactActivity: c.activity
            ) == c.hover)
            #expect(IslandHitPolicy.dragRegion(
                isExpanded: c.expanded, isDropTargeted: c.drop, hasActiveAlert: c.alert
            ) == c.drag)
        }
    }

    private func sample(
        deltaY: CGFloat, inverted: Bool, precise: Bool = true,
        phase: NSEvent.Phase = .changed, momentum: NSEvent.Phase = []
    ) -> IslandScrollGesture.Sample {
        IslandScrollInput.sample(
            deltaX: 0, deltaY: deltaY, phase: phase, momentumPhase: momentum,
            isPrecise: precise, isInverted: inverted, timestamp: 1
        )
    }

    @Test("Pulling the fingers down opens the island with natural scrolling on or off")
    func scrollDirection() {
        // With natural scrolling the event's delta follows the fingers; without it, it is the opposite.
        for sample in [sample(deltaY: 30, inverted: true), sample(deltaY: -30, inverted: false)] {
            var gesture = IslandScrollGesture()
            #expect(gesture.handle(sample, isExpanded: false, allowsTrackChange: false) == .open)
        }
        var gesture = IslandScrollGesture()
        #expect(gesture.handle(sample(deltaY: 30, inverted: false), isExpanded: false, allowsTrackChange: false) == nil)
    }

    @Test("A wheel's lines count as ten points, and the inertia after a swipe is marked as such")
    func scrollScaleAndPhase() {
        #expect(sample(deltaY: 3, inverted: true, precise: false).fingersDown == 30)
        #expect(sample(deltaY: 3, inverted: true, phase: .changed, momentum: .changed).phase == .momentum)
        #expect(sample(deltaY: 3, inverted: true, phase: .mayBegin).phase == .began)
        #expect(sample(deltaY: 3, inverted: true, phase: .cancelled).phase == .ended)
        #expect(sample(deltaY: 3, inverted: true, phase: []).phase == .none)
    }
}
