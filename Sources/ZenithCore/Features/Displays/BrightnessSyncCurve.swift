import Foundation

/// How bright an external display should be for a given brightness of the built-in one, per display.
///
/// The same slider position is not the same light: a MacBook panel reaches 500–1000 nits, a typical monitor 250–350,
/// so copying the percentage leaves one of them visibly brighter. The curve starts as a straight line (0 → 0, 1 → 1)
/// and learns from the user: each time they set an external display by hand while it follows the built-in one, the
/// pair (built-in brightness, their value) becomes a point, and the brightness in between is interpolated.
/// The idea of learning from manual changes is the one Lunar's Sync Mode uses (github.com/alin23/Lunar, MIT); this code
/// is Zenith's own.
public struct BrightnessSyncCurve: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        /// The built-in display's brightness, 0...1.
        public let source: Double
        /// The external display's brightness at that point, 0...1.
        public let target: Double

        public init(source: Double, target: Double) {
            self.source = min(max(source, 0), 1)
            self.target = min(max(target, 0), 1)
        }
    }

    /// Learned points, by `source`, with targets that never go down as the source goes up.
    public private(set) var points: [Point]

    /// A new point replaces the ones closer than this to it, so a drag teaches one point, not fifty.
    public static let minimumSourceGap = 0.08

    public init(points: [Point] = []) {
        self.points = []
        for point in points { learn(source: point.source, target: point.target) }
    }

    /// Whether the user has taught it anything.
    public var isLearned: Bool { !points.isEmpty }

    /// The external display's brightness for `source`: the learned points joined by straight lines, between the fixed
    /// ends 0 → 0 and 1 → 1 (a learned point at an end takes its place).
    public func target(forSource source: Double) -> Double {
        let source = min(max(source, 0), 1)
        var line = points
        if line.first.map({ $0.source > 0.000_1 }) ?? true { line.insert(Point(source: 0, target: 0), at: 0) }
        if line.last.map({ $0.source < 0.999_9 }) ?? true { line.append(Point(source: 1, target: 1)) }
        guard let upperIndex = line.firstIndex(where: { $0.source >= source }) else { return line.last?.target ?? source }
        let upper = line[upperIndex]
        guard upperIndex > 0 else { return upper.target }
        let lower = line[upperIndex - 1]
        let span = upper.source - lower.source
        guard span > 0 else { return upper.target }
        let fraction = (source - lower.source) / span
        return min(max(lower.target + (upper.target - lower.target) * fraction, 0), 1)
    }

    /// Takes (source, target) as the user's choice: points too close to it, and points that would make the curve go
    /// down on either side of it, give way.
    public mutating func learn(source: Double, target: Double) {
        let point = Point(source: source, target: target)
        points.removeAll { existing in
            abs(existing.source - point.source) < Self.minimumSourceGap
                || (existing.source < point.source && existing.target > point.target)
                || (existing.source > point.source && existing.target < point.target)
        }
        let index = points.firstIndex { $0.source > point.source } ?? points.count
        points.insert(point, at: index)
    }

    // MARK: Storage

    /// `[[source, target], …]`, as saved in the defaults.
    public var storedValue: [[Double]] { points.map { [$0.source, $0.target] } }

    public init(storedValue: Any?) {
        let pairs = (storedValue as? [Any] ?? []).compactMap { entry -> Point? in
            guard let pair = entry as? [Any], pair.count == 2,
                  let source = (pair[0] as? NSNumber)?.doubleValue, let target = (pair[1] as? NSNumber)?.doubleValue,
                  source.isFinite, target.isFinite else { return nil }
            return Point(source: source, target: target)
        }
        self.init(points: pairs)
    }
}
