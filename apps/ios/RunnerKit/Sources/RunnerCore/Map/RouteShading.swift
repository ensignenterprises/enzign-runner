/// The route split into pieces of one shade each, such as slow to fast.
public struct RouteShading: Equatable, Sendable {
    public struct Piece: Equatable, Sendable {
        /// From 0, the lowest value, up to `levels - 1`. Nil where nothing was measured.
        public var level: Int?
        public var places: [RouteTrack.Place]
    }

    public let pieces: [Piece]
    /// The values the first and last shade stand for. The slowest and fastest
    /// 5% share the end shades, so one odd reading doesn't flatten the rest.
    public let low: Double
    public let high: Double

    /// Nil when there is nothing to shade by. Pass the points of the same run.
    public init?(
        _ track: RouteTrack, points: [ChartPoint], levels: Int = 5, by value: (ChartPoint) -> Double?
    ) {
        let values = Self.smoothed(points.map(value))
        let sorted = values.compactMap { $0 }.sorted()
        guard levels > 0, sorted.count > 1 else { return nil }
        let low = sorted[(sorted.count - 1) * 5 / 100], high = sorted[(sorted.count - 1) * 95 / 100]
        self.low = low
        self.high = high

        func level(_ value: Double?) -> Int? {
            guard let value else { return nil }
            guard high > low else { return levels / 2 }
            return min(levels - 1, max(0, Int((value - low) / (high - low) * Double(levels))))
        }

        // Find the changes on the full run first. Thinning the line before
        // that would lose every change on a straight road.
        var pieces: [Piece] = [], start = 0.0
        for index in points.indices {
            let current = level(values[index])
            let isLast = index == points.count - 1
            guard isLast || level(values[index + 1]) != current else { continue }
            let end = isLast ? Double.infinity : (points[index].distance + points[index + 1].distance) / 2
            for line in track.part(from: start, to: end) {
                pieces.append(Piece(level: current, places: RouteTrack.simplified(line)))
            }
            start = end
        }
        self.pieces = pieces
    }

    /// The pieces of one shade, or those without a reading.
    public func parts(at level: Int?) -> [[RouteTrack.Place]] {
        pieces.filter { $0.level == level }.map(\.places)
    }

    /// Averages about 50 m to each side, so the line isn't a string of dots.
    private static func smoothed(_ values: [Double?]) -> [Double?] {
        values.indices.map { index in
            guard values[index] != nil else { return nil }
            let near = values[max(0, index - 5)...min(values.count - 1, index + 5)].compactMap { $0 }
            return near.reduce(0, +) / Double(near.count)
        }
    }
}
