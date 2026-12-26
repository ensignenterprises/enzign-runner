import Foundation

/// A hill with a start line and a finish line across the way. Both are fixed by
/// one run, because the uphill section of each run begins and ends somewhere
/// else. It holds real coordinates and must never be shared.
struct HillLine: Codable, Equatable, Sendable {
    /// A line across the way that counts only in one direction.
    struct Gate: Codable, Equatable, Sendable {
        var latitude: Double
        var longitude: Double
        /// The direction of the way there, as a part east and a part north.
        var east: Double
        var north: Double

        /// To each side, for both the width of the way and GPS error.
        static let reach = 30.0

        /// Meters past the line, and meters to the side of its middle.
        func offset(of point: RunTrace.Point) -> (past: Double, aside: Double) {
            let up = (point.latitude - latitude) * RouteTrack.Place.metersPerDegree
            let right = RouteTrack.Place.across(from: longitude, to: point.longitude)
                * RouteTrack.Place.metersPerDegree * cos(latitude * .pi / 180)
            return (right * east + up * north, right * north - up * east)
        }

        fileprivate func meters(to other: Self) -> Double {
            hypot(
                (other.latitude - latitude) * RouteTrack.Place.metersPerDegree,
                RouteTrack.Place.across(from: longitude, to: other.longitude)
                    * RouteTrack.Place.metersPerDegree * cos(latitude * .pi / 180)
            )
        }
    }

    /// One time from the start line to the finish line.
    struct Crossing: Equatable, Sendable {
        /// Meters from the start of the run.
        var start: Double
        var end: Double
        /// Running seconds from the start of the run.
        var from: Double
        var to: Double
        var heartRate: Double?
        /// Without a pause or a GPS gap, which would make the time wrong.
        var isClean: Bool

        var time: Double { to - from }
    }

    let start: Gate
    let finish: Gate
    /// The way from one line to the other and up to 100 m on both sides, as
    /// `RunTrace.packed`.
    private let way: Data
    /// Where the two lines are on the way, in meters.
    private let from: Double
    private let to: Double
    /// Meters gained.
    let gain: Double

    /// Meters from line to line.
    var length: Double { to - from }

    /// Meters on each side of a line that help to tell when it was crossed.
    private static let approach = 100.0

    /// Nil when the way isn't known for all of the hill.
    init?(_ climb: RunTrace.Climb, of trace: RunTrace) {
        let points = trace.part(from: climb.start, to: climb.end)
        guard points.count > 2, let first = points.first, let last = points.last,
              first.distance <= climb.start + 1, last.distance >= climb.end - 1,
              !points.dropFirst().contains(where: \.isAfterGap),
              let start = Self.gate(at: climb.start, of: trace), let finish = Self.gate(at: climb.end, of: trace) else { return nil }
        self.start = start
        self.finish = finish
        way = RunTrace.packed(trace.unbroken(from: climb.start - Self.approach, to: climb.end + Self.approach, around: climb.start))
        (from, to, gain) = (climb.start, climb.end, climb.gain)
    }

    private static func gate(at meters: Double, of trace: RunTrace) -> Gate? {
        // The direction over 60 m, so GPS error hardly turns the line.
        let part = trace.part(from: meters - 30, to: meters + 30)
        guard let a = part.first, let b = part.last, let middle = trace.part(from: meters - 1, to: meters).last else { return nil }
        let squeeze = cos(middle.latitude * .pi / 180)
        let east = RouteTrack.Place.across(from: a.longitude, to: b.longitude) * squeeze, north = b.latitude - a.latitude
        let size = hypot(east, north)
        guard size * RouteTrack.Place.metersPerDegree > 10 else { return nil }
        return Gate(latitude: middle.latitude, longitude: middle.longitude, east: east / size, north: north / size)
    }

    /// Whether at least this many meters of the hill are also on another one,
    /// the same way up. Two runs find the same hill with lines at slightly
    /// different places.
    func shares(_ meters: Double, with other: Self) -> Bool {
        // Most hills are nowhere near, and reading the way takes longer.
        guard min(length, other.length) >= meters,
              start.meters(to: other.start) <= max(length, other.length) - meters + 2 * Gate.reach,
              let own = track, let track = other.track else { return false }
        let places = own.lines.joined().map { place in
            track.nearest(latitude: place.latitude, longitude: place.longitude).flatMap { $0.away <= Gate.reach ? $0.place.distance : nil }
        }
        guard let first = places.firstIndex(where: { $0 != nil }), let last = places.lastIndex(where: { $0 != nil }),
              let begin = places[first], let end = places[last], end - begin >= meters else { return false }
        return places[first...last].count { $0 == nil } * 5 <= last - first
    }

    /// The way from line to line.
    private var track: RouteTrack? {
        RouteTrack(lines: RouteTrack(lines: [RunTrace.unpacked(way).map(\.place)])?.part(from: from, to: to) ?? [])
    }

    /// Every time a run went up between the two lines, along the same way.
    func crossings(in trace: RunTrace) -> [Crossing] {
        let points = trace.points, way = RunTrace.unpacked(way), hill = way.filter { $0.distance >= from && $0.distance <= to }
        var found: [Crossing] = [], open: (index: Int, at: RunTrace.Point)?
        var before = points.first.map { (start.offset(of: $0), finish.offset(of: $0)) }
        for index in points.indices.dropFirst() {
            let now = (start.offset(of: points[index]), finish.offset(of: points[index])), last = before ?? now
            before = now
            // The last time over the start line counts, so waiting there doesn't.
            if let share = Self.crossed(last.0, now.0) {
                open = (index, points[index - 1].moved(share, towards: points[index]))
            }
            guard let first = open, let share = Self.crossed(last.1, now.1) else { continue }
            let end = points[index - 1].moved(share, towards: points[index])
            let part = [first.at] + points[first.index..<index] + [end]
            guard Self.isAlong(hill, part) else { continue }
            // Their own distance next to that of the way, such as 1.02.
            let stretch = min(max((end.distance - first.at.distance) / length, 0.9), 1.1)
            let a = Self.steadied(first.at, crossing: from, of: way, in: trace, stretch: stretch)
            let b = Self.steadied(end, crossing: to, of: way, in: trace, stretch: stretch)
            found.append(Crossing(
                start: a.distance, end: b.distance, from: a.time, to: b.time,
                heartRate: Self.heartRate(of: part), isClean: !points[first.index...index].contains(where: \.isAfterGap)
            ))
            open = nil
        }
        return found
    }

    /// GPS drifts for a while in one direction, so where a run crosses a line
    /// can be 10 m off. The device's distance doesn't drift. Many places before
    /// and after the line together say where in the run it really was.
    private static func steadied(
        _ point: RunTrace.Point, crossing line: Double, of way: [RunTrace.Point], in trace: RunTrace, stretch: Double
    ) -> RunTrace.Point {
        let near = way.filter { abs($0.distance - line) <= 1.5 * approach }
        guard let track = RouteTrack(lines: [near.map(\.place)]) else { return point }
        let there = trace.unbroken(from: point.distance - approach, to: point.distance + approach, around: point.distance)
        let shifts = there.compactMap { place -> Double? in
            guard let (on, away) = track.nearest(latitude: place.latitude, longitude: place.longitude), away <= 25,
                  // Past the end of the way, everything is closest to its end.
                  on.distance > near[0].distance, on.distance < near[near.count - 1].distance else { return nil }
            return place.distance + (line - on.distance) * stretch - point.distance
        }
        guard shifts.count >= 4 else { return point }
        let shift = shifts.reduce(0, +) / Double(shifts.count)
        return abs(shift) <= Gate.reach ? trace.part(from: point.distance + shift - 1, to: point.distance + shift).last ?? point : point
    }

    /// How far between two points the line is. Nil when it wasn't crossed.
    private static func crossed(_ a: (past: Double, aside: Double), _ b: (past: Double, aside: Double)) -> Double? {
        guard a.past < 0, b.past >= 0 else { return nil }
        let share = -a.past / (b.past - a.past)
        return abs(a.aside + (b.aside - a.aside) * share) <= Gate.reach ? share : nil
    }

    /// Whether some points stay near the way and are about as long.
    private static func isAlong(_ way: [RunTrace.Point], _ part: [RunTrace.Point]) -> Bool {
        func length(_ points: [RunTrace.Point]) -> Double { zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.meters(to: $1.1) } }
        let whole = length(way)
        guard abs(length(part) - whole) <= 30 + 0.05 * whole, let track = RouteTrack(lines: [way.map(\.place)]) else { return false }
        func stays(_ points: [RunTrace.Point], near track: RouteTrack) -> Bool {
            points.allSatisfy { point in
                track.nearest(latitude: point.latitude, longitude: point.longitude).map { $0.away <= TraceMatch.lost } ?? false
            }
        }
        // Both ways, or a short cut across a bend would pass.
        guard stays(part, near: track), let own = RouteTrack(lines: [part.map(\.place)]) else { return false }
        return part.contains(where: \.isAfterGap) || stays(way, near: own)
    }

    /// Nil when it is known for less than half of the time.
    private static func heartRate(of points: [RunTrace.Point]) -> Double? {
        let steps = zip(points, points.dropFirst()).map { (seconds: $1.time - $0.time, bpm: $1.heartRate) }
        let known = steps.reduce(0) { $0 + ($1.bpm == nil ? 0 : $1.seconds) }
        guard known > 0, known >= 0.5 * steps.reduce(0, { $0 + $1.seconds }) else { return nil }
        return steps.reduce(0) { $0 + $1.seconds * ($1.bpm ?? 0) } / known
    }
}

extension RunTrace.Point {
    var place: RouteTrack.Place {
        RouteTrack.Place(latitude: latitude, longitude: longitude, distance: distance, time: time)
    }
}
