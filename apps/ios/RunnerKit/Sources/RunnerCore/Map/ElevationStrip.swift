/// The height of a run over its running time, ready to draw above a scrubber.
/// Missing readings split it into several lines.
public struct ElevationStrip: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        /// From 0 at the start to 1 at the finish.
        public var x: Double
        /// From 0 at the highest point to 1 at the lowest.
        public var y: Double
    }

    public let lines: [[Point]]

    /// All of the run, or only the part between two running times, such as one
    /// hill. Nil when it has no elevation.
    public init?(_ run: RunAnalysis, from start: Double = 0, to end: Double? = nil) {
        // The last point can be a hair later than the end.
        let end = end ?? run.total.time, points = run.points.filter { start <= $0.time && $0.time <= end + 0.01 }
        let heights = points.compactMap(\.altitude)
        guard end > start, let low = heights.min(), let high = heights.max() else { return nil }
        // More points than this don't show on a phone.
        let step = max(1, points.count / 300)
        var lines: [[Point]] = [[]]
        for (index, point) in points.enumerated() {
            guard let altitude = point.altitude else {
                lines.append([])
                continue
            }
            let next = index + 1 < points.count ? points[index + 1].altitude : nil
            guard lines[lines.count - 1].isEmpty || next == nil || index % step == 0 else { continue }
            lines[lines.count - 1].append(Point(
                x: min(1, (point.time - start) / (end - start)), y: high > low ? (high - altitude) / (high - low) : 0.5
            ))
        }
        self.lines = lines.filter { $0.count > 1 }
        if self.lines.isEmpty { return nil }
    }

    /// Heights at some times. It ends early when `duration` is longer.
    init?(_ heights: [(time: Double, height: Double)], over duration: Double) {
        guard heights.count > 1, duration > 0, let low = heights.map(\.height).min(), let high = heights.map(\.height).max() else { return nil }
        // More points than this don't show on a phone.
        let step = max(1, heights.count / 300), shown = stride(from: 0, to: heights.count - 1, by: step).map { heights[$0] } + [heights[heights.count - 1]]
        lines = [shown.map { Point(x: min(1, max(0, $0.time / duration)), y: high > low ? (high - $0.height) / (high - low) : 0.5) }]
    }
}
