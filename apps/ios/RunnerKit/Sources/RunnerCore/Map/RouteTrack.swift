import Foundation

/// Where a run went, tied to its distance and time, for drawing it on the
/// owner's own map. It holds real coordinates, start and finish included, so
/// never put it in anything shared. `RouteShape` is for that.
public struct RouteTrack: Equatable, Sendable {
    public struct Place: Equatable, Sendable {
        public var latitude: Double
        public var longitude: Double
        /// Meters from the start of the run.
        public var distance: Double
        /// Running seconds, pauses left out.
        public var time: Double

        init(latitude: Double, longitude: Double, distance: Double, time: Double) {
            (self.latitude, self.longitude, self.distance, self.time) = (latitude, longitude, distance, time)
        }

        /// Only a place, on no line.
        public init(latitude: Double, longitude: Double) { self.init(latitude: latitude, longitude: longitude, distance: 0, time: 0) }
    }

    /// A stop on a hike of a minute or more.
    public struct Rest: Equatable, Sendable {
        public var place: Place
        public var seconds: Double
    }

    /// Lines to draw, in order. A pause or a GPS gap starts a new one, because
    /// nobody knows the way taken in between.
    public let lines: [[Place]]
    /// Nil when GPS found the runner well after the start, or the start is hidden.
    public let start: Place?
    public let rests: [Rest]
    public let highest: Place?

    /// Nil when there is no route to draw. With a key, the area around the start
    /// and finish is left out, by the same rule as in a shared picture.
    public init?(_ recording: RunRecording, _ run: RunAnalysis, hidingEndsWith key: PrivacyKey? = nil) {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        let route = recording.cleanRoute(clock)
        let steps = zip(route, route.dropFirst()).map { $0.distance(to: $1) }
        // Some recorders save a point only now and then, which isn't a gap.
        let longest = max(50, 5 * (steps.isEmpty ? 0 : steps.sorted()[steps.count / 2]))

        var lines: [[Place]] = []
        for part in key.map({ RouteShape.visible(recording, key: $0) }) ?? [route] {
            var previous: RoutePoint?
            for point in part {
                let time = clock.active(point.time)
                let place = Place(
                    latitude: point.latitude, longitude: point.longitude,
                    distance: run.tracks.distance.value(at: time), time: time
                )
                // Ran far but ended up close by, such as out and back through a tunnel.
                // Without the scale of the whole run, which nothing on a shared line may show.
                let ran = run.tracks.canPlaceDistance ? (place.distance - (lines.last?.last?.distance ?? 0)) / run.tracks.distanceStretch : 0
                if let previous, max(previous.distance(to: point), ran) <= longest,
                   !clock.hasPause(from: previous.time, to: point.time) {
                    lines[lines.count - 1].append(place)
                } else {
                    lines.append([place])
                }
                previous = point
            }
        }
        lines.removeAll { $0.count < 2 }
        guard !lines.isEmpty else { return nil }
        self.lines = lines
        // GPS often needs a few seconds, which doesn't show on a map.
        let first = lines[0][0]
        let isStart = run.tracks.canPlaceDistance ? first.distance <= 50 : first.time <= 15
        start = key == nil && isStart ? first : nil

        guard run.tracks.canPlaceDistance else {
            rests = []
            highest = nil
            return
        }
        rests = run.tracks.stops.compactMap { stop in
            Self.place(at: run.tracks.distance.value(at: stop.start), in: lines)
                .map { Rest(place: $0, seconds: stop.end - stop.start) }
        }
        highest = run.points.filter { $0.altitude != nil }.max { ($0.altitude ?? 0) < ($1.altitude ?? 0) }
            .flatMap { Self.place(at: $0.distance, in: lines) }
    }

    /// Only lines, for the map of every run. Nil when there are none.
    init?(lines: [[Place]]) {
        self.lines = lines.filter { $0.count >= 2 }
        guard !self.lines.isEmpty else { return nil }
        (start, rests, highest) = (nil, [], nil)
    }

    /// Nil inside a gap, instead of a guess.
    public func place(at distance: Double) -> Place? { Self.place(at: distance, in: lines) }

    /// Close enough to the highest point that their markers would overlap.
    public func isAtTheTop(_ rest: Rest) -> Bool {
        highest.map { rest.place.meters(toLatitude: $0.latitude, longitude: $0.longitude) < 100 } ?? false
    }

    /// The place on the route closest to a point on the map, and how many
    /// meters away it is.
    public func nearest(latitude: Double, longitude: Double) -> (place: Place, away: Double)? {
        var best: (place: Place, away: Double)?
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) {
                let share = a.share(towards: b, nearestTo: (latitude, longitude))
                let place = a.moved(share, towards: b)
                let away = place.meters(toLatitude: latitude, longitude: longitude)
                if away < best?.away ?? .infinity { best = (place, away) }
            }
        }
        return best
    }

    /// The route between two distances, such as one hill or a record.
    public func part(from start: Double, to end: Double) -> [[Place]] {
        lines.compactMap { line in
            guard end > start, let first = line.first, let last = line.last,
                  first.distance < end, last.distance > start else { return nil }
            var part = line.filter { $0.distance > start && $0.distance < end }
            if start >= first.distance, let edge = Self.place(at: start, in: [line]) { part.insert(edge, at: 0) }
            if end <= last.distance, let edge = Self.place(at: end, in: [line]) { part.append(edge) }
            return part.count >= 2 ? part : nil
        }
    }

    /// A line in pieces that meet, each about `meters` long. A replay changes
    /// only the piece the runner is on, because a map that has to redraw the
    /// whole route for every frame falls behind.
    public static func pieces(_ line: [Place], every meters: Double) -> [[Place]] {
        guard let first = line.first, line.count > 1 else { return [] }
        var pieces = [[first]]
        for (index, place) in line.enumerated().dropFirst() {
            pieces[pieces.count - 1].append(place)
            let isFull = place.distance - (pieces[pieces.count - 1].first?.distance ?? 0) >= meters
            if isFull, index < line.count - 1 { pieces.append([place]) }
        }
        return pieces
    }

    /// Fewer points for drawing: none is further than `tolerance` meters from
    /// the line that is left.
    public static func simplified(_ line: [Place], tolerance: Double = 3) -> [Place] {
        guard line.count > 2 else { return line }
        var keeps = [Bool](repeating: false, count: line.count)
        keeps[0] = true
        keeps[line.count - 1] = true
        var open = [(0, line.count - 1)]
        while let (from, to) = open.popLast() {
            guard to - from > 1 else { continue }
            var furthest = 0.0, at = from
            for index in (from + 1)..<to {
                let point = line[index]
                let share = line[from].share(towards: line[to], nearestTo: (point.latitude, point.longitude))
                let away = line[from].moved(share, towards: line[to])
                    .meters(toLatitude: point.latitude, longitude: point.longitude)
                if away > furthest { (furthest, at) = (away, index) }
            }
            guard furthest > tolerance else { continue }
            keeps[at] = true
            open += [(from, at), (at, to)]
        }
        return zip(line, keeps).filter(\.1).map(\.0)
    }

    /// Distance places this close to the end of a line still belong to it.
    private static let slack = 10.0

    static func place(at distance: Double, in lines: [[Place]]) -> Place? {
        var closest: (line: [Place], off: Double)?
        for line in lines {
            guard let first = line.first, let last = line.last else { continue }
            let off = max(first.distance - distance, distance - last.distance, 0)
            if off < closest?.off ?? .infinity { closest = (line, off) }
        }
        guard let closest, closest.off <= slack else { return nil }
        let line = closest.line
        var low = 0, high = line.count - 1
        if distance <= line[low].distance { return line[low] }
        if distance >= line[high].distance { return line[high] }
        while high - low > 1 {
            let middle = (low + high) / 2
            if line[middle].distance < distance { low = middle } else { high = middle }
        }
        let width = line[high].distance - line[low].distance
        return width > 0 ? line[low].moved((distance - line[low].distance) / width, towards: line[high]) : line[high]
    }
}

extension RouteTrack.Place {
    static let metersPerDegree = 111_195.0

    /// Meters along the ground, for places a few kilometers apart at most.
    func meters(toLatitude latitude: Double, longitude: Double) -> Double {
        let (east, north) = offset(toLatitude: latitude, longitude: longitude)
        return hypot(east, north)
    }

    /// Degrees clockwise from north. Nil when both are the same place.
    func heading(to other: Self) -> Double? {
        let (east, north) = offset(toLatitude: other.latitude, longitude: other.longitude)
        guard hypot(east, north) > 0.5 else { return nil }
        let degrees = atan2(east, north) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }

    func moved(_ share: Double, towards other: Self) -> Self {
        func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * share }
        let east = longitude + Self.across(from: longitude, to: other.longitude) * share
        return Self(
            latitude: between(latitude, other.latitude),
            longitude: east > 180 ? east - 360 : east < -180 ? east + 360 : east,
            distance: between(distance, other.distance), time: between(time, other.time)
        )
    }

    /// How far along the line to `other`, from 0 to 1, a point is closest to.
    func share(towards other: Self, nearestTo point: (latitude: Double, longitude: Double)) -> Double {
        let line = offset(toLatitude: other.latitude, longitude: other.longitude)
        let away = offset(toLatitude: point.latitude, longitude: point.longitude)
        let length = line.east * line.east + line.north * line.north
        guard length > 0 else { return 0 }
        return min(1, max(0, (line.east * away.east + line.north * away.north) / length))
    }

    private func offset(toLatitude other: Double, longitude otherLongitude: Double) -> (east: Double, north: Double) {
        let squeeze = cos((latitude + other) / 2 * .pi / 180)
        let across = Self.across(from: longitude, to: otherLongitude)
        return (across * squeeze * Self.metersPerDegree, (other - latitude) * Self.metersPerDegree)
    }

    /// Degrees east, the short way around at the 180th meridian.
    static func across(from: Double, to: Double) -> Double {
        let across = to - from
        return across > 180 ? across - 360 : across < -180 ? across + 360 : across
    }
}
