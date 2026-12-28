import Foundation

/// Finds the trail that a finished hike went along, to call it by its name.
extension TrailList {
    /// Meters. GPS is off by some of it in a valley, and the map by the rest.
    private static let near = 40.0
    /// The hike has to be mostly on the trail, but needn't reach its end.
    private static let leastOnTrail = 0.5, leastOfTrail = 0.3

    /// Nil when the hike went somewhere else, or along bits of many trails.
    /// `lines` are the parts of the hike between pauses and GPS gaps.
    public func trail(along lines: [[RouteTrack.Place]]) -> Trail? {
        let lines = lines.filter { $0.count > 1 }
        guard let origin = lines.first?.first, let box = Box(lines.joined()) else { return nil }
        let hike = Way(lines, from: origin), places = hike.evenly(120)
        // Enough to leave out most trails without looking closer.
        let few = places.enumerated().filter { $0.offset % 10 == 5 }.map(\.element)
        var best: (score: Double, trail: Trail)?
        for one in known where one.box.overlaps(box) {
            let way = Way([one.line], from: origin)
            guard way.share(of: few, within: Self.near) >= 0.3 else { continue }
            let onTrail = way.share(of: places, within: Self.near)
            guard onTrail >= Self.leastOnTrail else { continue }
            let ofTrail = hike.share(of: way.evenly(100), within: Self.near)
            guard ofTrail >= Self.leastOfTrail else { continue }
            // A loop over two trails fits better than either of them, and one
            // trail fits better than a loop that shares it.
            if onTrail * ofTrail > best?.score ?? 0 { best = (onTrail * ofTrail, one.trail) }
        }
        return best?.trail
    }

    /// Lines in meters around a place, which is quick to measure in. Good for
    /// about a hundred kilometers.
    private struct Way {
        typealias Point = (x: Double, y: Double)

        private let lines: [[Point]]
        private let low: Point
        private let high: Point

        init(_ lines: [[RouteTrack.Place]], from origin: RouteTrack.Place) {
            let north = RouteTrack.Place.metersPerDegree, east = north * cos(origin.latitude * .pi / 180)
            self.lines = lines.map { line in
                line.map {
                    (RouteTrack.Place.across(from: origin.longitude, to: $0.longitude) * east, ($0.latitude - origin.latitude) * north)
                }
            }
            let all = self.lines.joined()
            low = (all.map(\.x).min() ?? 0, all.map(\.y).min() ?? 0)
            high = (all.map(\.x).max() ?? 0, all.map(\.y).max() ?? 0)
        }

        /// About so many places with the same distance between them.
        func evenly(_ count: Int) -> [Point] {
            let pieces = lines.flatMap { zip($0, $0.dropFirst()).map { (a: $0, b: $1, length: hypot($1.x - $0.x, $1.y - $0.y)) } }
            let step = pieces.reduce(0) { $0 + $1.length } / Double(count)
            guard step > 0 else { return [] }
            var points: [Point] = [], next = step / 2, before = 0.0
            for piece in pieces {
                while next <= before + piece.length, points.count < count {
                    let share = (next - before) / piece.length
                    points.append((piece.a.x + (piece.b.x - piece.a.x) * share, piece.a.y + (piece.b.y - piece.a.y) * share))
                    next += step
                }
                before += piece.length
            }
            return points
        }

        /// How many of some places are close to this way, from 0 to 1.
        func share(of points: [Point], within meters: Double) -> Double {
            guard !points.isEmpty else { return 0 }
            return Double(points.count { isNear($0, within: meters) }) / Double(points.count)
        }

        private func isNear(_ point: Point, within meters: Double) -> Bool {
            guard low.x - meters <= point.x, point.x <= high.x + meters, low.y - meters <= point.y, point.y <= high.y + meters else { return false }
            return lines.contains { line in
                zip(line, line.dropFirst()).contains { a, b in
                    let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
                    let share = length > 0 ? min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length)) : 0
                    let away = (x: a.x + share * dx - point.x, y: a.y + share * dy - point.y)
                    return away.x * away.x + away.y * away.y <= meters * meters
                }
            }
        }
    }
}
