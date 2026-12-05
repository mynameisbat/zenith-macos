import CoreGraphics
import Foundation
import Testing
@testable import ZenithCore

@Suite("Pinned image layout")
struct PinnedImageLayoutTests {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)

    @Test("PIN-01: An area just captured is pinned exactly where it was, at 100%")
    func testAnchoredAtCapture() {
        let area = CGRect(x: 300, y: 200, width: 400, height: 250)
        let placed = PinnedImageLayout.initialPlacement(naturalSize: area.size, anchor: area, visibleFrame: screen)
        #expect(placed.frame == area)
        #expect(placed.scale == 1)
    }

    @Test("PIN-02: An anchor reaching past the screen is moved inside it, not resized")
    func testAnchorKeptOnScreen() {
        let area = CGRect(x: 1400, y: -50, width: 300, height: 200)
        let placed = PinnedImageLayout.initialPlacement(naturalSize: area.size, anchor: area, visibleFrame: screen)
        #expect(placed.frame.size == area.size)
        #expect(placed.frame.maxX == screen.maxX && placed.frame.minY == screen.minY)
    }

    @Test("PIN-03: Without a place, a small picture opens at 100% in the middle; later pins cascade")
    func testCentredAndCascade() {
        let first = PinnedImageLayout.initialPlacement(naturalSize: CGSize(width: 400, height: 300), anchor: nil, visibleFrame: screen)
        #expect(first.scale == 1)
        #expect(first.frame == CGRect(x: 556, y: 322, width: 400, height: 300))

        let second = PinnedImageLayout.initialPlacement(naturalSize: CGSize(width: 400, height: 300), anchor: nil, visibleFrame: screen, cascadeIndex: 1)
        #expect(second.frame.origin == CGPoint(x: 556 + 24, y: 322 - 24))
    }

    @Test("PIN-04: A picture larger than the screen opens shrunk to 80% of it, keeping its proportions")
    func testLargeFits() {
        let placed = PinnedImageLayout.initialPlacement(naturalSize: CGSize(width: 3000, height: 1000), anchor: nil, visibleFrame: screen)
        #expect(abs(placed.frame.width - 1512 * 0.8) < 0.01)
        #expect(abs(placed.frame.width / placed.frame.height - 3) < 0.001)
        #expect(screen.contains(placed.frame))
    }

    @Test("PIN-05: Zooming keeps the point under the pointer over the same spot of the picture")
    func testZoomAroundFocus() {
        let frame = CGRect(x: 100, y: 100, width: 400, height: 200)
        let focus = CGPoint(x: 200, y: 150)  // a quarter across, a quarter up
        let zoomed = PinnedImageLayout.zoomed(frame: frame, naturalSize: frame.size, to: 2, around: focus)
        #expect(zoomed.scale == 2)
        #expect(zoomed.frame.size == CGSize(width: 800, height: 400))
        #expect(abs(zoomed.frame.minX + zoomed.frame.width * 0.25 - focus.x) < 0.001)
        #expect(abs(zoomed.frame.minY + zoomed.frame.height * 0.25 - focus.y) < 0.001)
    }

    @Test("PIN-06: The zoom stays between 10% and 400%, and no side gets shorter than 40 pt")
    func testZoomClamped() {
        let natural = CGSize(width: 1000, height: 800)
        #expect(PinnedImageLayout.clampedScale(9, naturalSize: natural) == 4)
        #expect(PinnedImageLayout.clampedScale(0.01, naturalSize: natural) == 0.1)
        // A thin strip: 40 pt is 20% of its 200 pt height.
        #expect(PinnedImageLayout.clampedScale(0.05, naturalSize: CGSize(width: 2000, height: 200)) == 0.2)
        #expect(PinnedImageLayout.clampedScale(.nan, naturalSize: natural) == 1)
        // Twenty lines of scrolling double the zoom; twenty down halve it.
        #expect(abs(PinnedImageLayout.scale(afterScrolling: 20, from: 1) - 2) < 0.0001)
        #expect(abs(PinnedImageLayout.scale(afterScrolling: -20, from: 1) - 0.5) < 0.0001)
    }

    @Test("PIN-07: Opacity steps through its levels and stays at the ends; the zoom reads as a percentage")
    func testOpacityAndPercent() {
        #expect(PinnedImageOpacity.step(from: 1, direction: 1) == 0.8)
        #expect(PinnedImageOpacity.step(from: 0.2, direction: 1) == 0.2)
        #expect(PinnedImageOpacity.step(from: 1, direction: -1) == 1)
        #expect(PinnedImageOpacity.step(from: 0.55, direction: -1) == 0.8)
        #expect(PinnedImageLayout.percentText(1) == "100%")
        #expect(PinnedImageLayout.percentText(0.346) == "35%")
    }

    @Test("PIN-08: A picture with no usable size still gets a valid frame")
    func testDegenerateSize() {
        let placed = PinnedImageLayout.initialPlacement(naturalSize: .zero, anchor: nil, visibleFrame: screen)
        #expect(placed.frame.width >= PinnedImageLayout.minimumSide && placed.frame.height >= PinnedImageLayout.minimumSide)
        #expect(placed.scale.isFinite)
    }
}
