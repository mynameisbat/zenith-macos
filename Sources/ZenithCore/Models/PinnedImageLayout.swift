import CoreGraphics
import Foundation

/// Where a picture pinned to the screen first appears, how it zooms and how see-through it can be.
///
/// A pin is a borderless floating window that shows one picture above other windows (a reference to copy from, a
/// design to match). Everything here is AppKit coordinates (origin bottom-left, y up) in points; the window is the
/// picture, so the frame's aspect ratio is always the picture's.
public enum PinnedImageLayout {
    /// The smallest zoom, as a fraction of the picture's natural size.
    public static let minimumScale: CGFloat = 0.1
    /// The largest zoom.
    public static let maximumScale: CGFloat = 4
    /// Neither side of a pin is ever shorter than this, whatever the zoom, so it can still be grabbed and closed.
    public static let minimumSide: CGFloat = 40
    /// A pin opened without a place of its own is never larger than this share of the screen's visible frame.
    public static let maximumScreenShare: CGFloat = 0.8
    /// How far each new pin without a place of its own is moved from the previous one, right and down.
    public static let cascadeStep: CGFloat = 24
    /// Scroll-wheel lines per doubling of the zoom.
    public static let linesPerDoubling: CGFloat = 20

    /// The first frame of a pin, and the zoom it starts at.
    ///
    /// - Parameters:
    ///   - naturalSize: the picture's size in points at 100% (pixels divided by the scale it was taken at).
    ///   - anchor: where the picture was on screen (an area just captured): the pin covers exactly that place, so
    ///     the captured area seems to stay where it was. Moved inside `visibleFrame` if it reaches past it.
    ///   - visibleFrame: the visible frame of the screen the pin opens on.
    ///   - cascadeIndex: how many pins without a place of their own are already open; each is moved by `cascadeStep`.
    public static func initialPlacement(
        naturalSize: CGSize,
        anchor: CGRect?,
        visibleFrame: CGRect,
        cascadeIndex: Int = 0
    ) -> (frame: CGRect, scale: CGFloat) {
        let natural = sanitized(naturalSize)
        if let anchor, anchor.width >= 1, anchor.height >= 1 {
            let scale = clampedScale(anchor.width / natural.width, naturalSize: natural)
            let size = CGSize(width: natural.width * scale, height: natural.height * scale)
            let frame = keptInside(CGRect(origin: anchor.origin, size: size), visibleFrame: visibleFrame)
            return (frame, scale)
        }

        let fit = min(
            1,
            visibleFrame.width * maximumScreenShare / natural.width,
            visibleFrame.height * maximumScreenShare / natural.height
        )
        let scale = clampedScale(fit, naturalSize: natural)
        let size = CGSize(width: natural.width * scale, height: natural.height * scale)
        let offset = cascadeStep * CGFloat(max(0, cascadeIndex) % 8)
        let origin = CGPoint(
            x: visibleFrame.midX - size.width / 2 + offset,
            y: visibleFrame.midY - size.height / 2 - offset
        )
        return (keptInside(CGRect(origin: origin, size: size), visibleFrame: visibleFrame), scale)
    }

    /// The frame after zooming from `scale` to `newScale` around `focus` (a point in the frame, usually the pointer),
    /// which stays over the same spot of the picture. Returns the frame and the zoom actually used (clamped).
    public static func zoomed(
        frame: CGRect,
        naturalSize: CGSize,
        to newScale: CGFloat,
        around focus: CGPoint? = nil
    ) -> (frame: CGRect, scale: CGFloat) {
        let natural = sanitized(naturalSize)
        let scale = clampedScale(newScale, naturalSize: natural)
        let size = CGSize(width: natural.width * scale, height: natural.height * scale)
        let point = focus ?? CGPoint(x: frame.midX, y: frame.midY)
        // Where the focus is in the picture, 0...1 on each axis.
        let fx = frame.width > 0 ? min(max((point.x - frame.minX) / frame.width, 0), 1) : 0.5
        let fy = frame.height > 0 ? min(max((point.y - frame.minY) / frame.height, 0), 1) : 0.5
        let origin = CGPoint(x: point.x - size.width * fx, y: point.y - size.height * fy)
        return (CGRect(origin: origin, size: size), scale)
    }

    /// The zoom after a scroll of `deltaY` lines (positive is up, which zooms in): `linesPerDoubling` lines double it.
    public static func scale(afterScrolling deltaY: CGFloat, from scale: CGFloat) -> CGFloat {
        scale * pow(2, deltaY / linesPerDoubling)
    }

    /// The zoom clamped to `minimumScale...maximumScale`, and never so small that a side is under `minimumSide` (a
    /// picture smaller than that is enlarged past `maximumScale` until it is not).
    public static func clampedScale(_ scale: CGFloat, naturalSize: CGSize) -> CGFloat {
        let natural = sanitized(naturalSize)
        let floorForSide = minimumSide / min(natural.width, natural.height)
        let lower = max(minimumScale, floorForSide)
        let upper = max(maximumScale, floorForSide)
        guard scale.isFinite else { return min(max(1, lower), upper) }
        return min(max(scale, lower), upper)
    }

    /// "100%", "35%": the zoom as the pin shows it while it changes.
    public static func percentText(_ scale: CGFloat) -> String {
        "\(Int((scale * 100).rounded()))%"
    }

    /// The frame moved (not resized) so it lies inside `visibleFrame` where it fits; a frame larger than the screen
    /// keeps its top-left corner on screen.
    public static func keptInside(_ frame: CGRect, visibleFrame: CGRect) -> CGRect {
        var origin = frame.origin
        if frame.width <= visibleFrame.width {
            origin.x = min(max(origin.x, visibleFrame.minX), visibleFrame.maxX - frame.width)
        } else {
            origin.x = visibleFrame.minX
        }
        if frame.height <= visibleFrame.height {
            origin.y = min(max(origin.y, visibleFrame.minY), visibleFrame.maxY - frame.height)
        } else {
            origin.y = visibleFrame.maxY - frame.height
        }
        return CGRect(origin: origin, size: frame.size)
    }

    private static func sanitized(_ size: CGSize) -> CGSize {
        CGSize(
            width: size.width.isFinite && size.width >= 1 ? size.width : 1,
            height: size.height.isFinite && size.height >= 1 ? size.height : 1
        )
    }
}

/// How see-through a pin is: the context menu offers these, and ⌥-scrolling steps through them.
public enum PinnedImageOpacity {
    public static let levels: [CGFloat] = [1, 0.8, 0.6, 0.4, 0.2]

    /// The next level in `direction` (+1 more see-through, -1 less), staying at the ends.
    public static func step(from opacity: CGFloat, direction: Int) -> CGFloat {
        let index = levels.enumerated().min { abs($0.element - opacity) < abs($1.element - opacity) }?.offset ?? 0
        let next = min(max(index + (direction > 0 ? 1 : direction < 0 ? -1 : 0), 0), levels.count - 1)
        return levels[next]
    }
}
