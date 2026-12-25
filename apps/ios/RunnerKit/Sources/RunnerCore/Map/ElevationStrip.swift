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

    /// Nil when the run has no elevation.
    public init?(_ run: RunAnalysis) {
        let heights = run.points.compactMap(\.altitude)
        guard run.total.time > 0, let low = heights.min(), let high = heights.max() else { return nil }
        // More points than this don't show on a phone.
        let step = max(1, run.points.count / 300)
        var lines: [[Point]] = [[]]
        for (index, point) in run.points.enumerated() {
            guard let altitude = point.altitude else {
                lines.append([])
                continue
            }
            let next = index + 1 < run.points.count ? run.points[index + 1].altitude : nil
            guard lines[lines.count - 1].isEmpty || next == nil || index % step == 0 else { continue }
            lines[lines.count - 1].append(Point(
                x: min(1, point.time / run.total.time), y: high > low ? (high - altitude) / (high - low) : 0.5
            ))
        }
        self.lines = lines.filter { $0.count > 1 }
        if self.lines.isEmpty { return nil }
    }
}
