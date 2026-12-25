/// The circles around the start and finish that nothing shared may enter.
///
/// GPS can begin with an old position, lock on late, drift into place or drop
/// out early, so no single point can be trusted to be the start. Instead, every
/// point from the first steady minute of GPS gets a circle wide enough to reach
/// back to the start from there. If any of those points is right, everything
/// within `distance` of the real start is covered.
struct HiddenPlaces {
    /// How far around the real start and finish is always hidden, in meters.
    static let distance = 200.0

    struct Circle {
        let center: RoutePoint
        let radius: Double
    }

    private(set) var circles: [Circle] = []
    /// GPS never held for a minute, so nobody can say where the start was.
    private(set) var isUnknown = false

    init(_ recording: RunRecording, route: [RoutePoint], clock: ActiveClock, key: PrivacyKey) {
        let length = clock.duration
        let samples = clock.active(recording.distance.filter { $0.amount > 0 })
        let backward = samples.map {
            Measured(start: length - $0.span.end, end: length - $0.span.start, amount: $0.amount)
        }
        // Cleaning can keep a wrong point and drop a right one, so use both sets.
        for points in [recording.route.filter(\.isUsable), route] {
            let timed = points.map { (time: clock.active($0.time), point: $0) }
            hideStart(timed, samples: samples, length: length, key: key)
            // The finish is the start of the run played backward.
            hideStart(timed.map { (length - $0.time, $0.point) }, samples: backward, length: length, key: key)
        }
    }

    func contains(_ point: RoutePoint) -> Bool {
        isUnknown || circles.contains { $0.center.distance(to: point) <= $0.radius }
    }

    func touches(lineFrom a: RoutePoint, to b: RoutePoint) -> Bool {
        isUnknown || circles.contains { $0.center.distance(toLineFrom: a, to: b) <= $0.radius }
    }

    private mutating func hideStart(
        _ points: [(time: Double, point: RoutePoint)], samples: [Measured], length: Double, key: PrivacyKey
    ) {
        let covered = Coverage(points.map { Span(start: $0.time, end: $0.time) }, joining: 15, until: length)
        guard let steady = covered.spans.first(where: { $0.end - $0.start >= 60 }) else {
            isUnknown = true
            return
        }
        // 25 m more because the drawn line skips points and can cut a corner.
        let margin = Self.distance + PrivacyKey.shift.upperBound + 25
        for (time, point) in points where time <= steady.start + 60 {
            insert(Circle(
                center: key.center(near: point),
                radius: margin + point.accuracy + Self.furthest(samples, until: time)
            ))
        }
    }

    /// Keeps only circles that aren't inside another one.
    private mutating func insert(_ new: Circle) {
        func isInside(_ a: Circle, _ b: Circle) -> Bool { a.center.distance(to: b.center) + a.radius <= b.radius + 1 }
        if circles.contains(where: { isInside(new, $0) }) { return }
        circles.removeAll { isInside($0, new) }
        circles.append(new)
    }

    /// The most someone can have moved since the start: the measured distance,
    /// and 8 m/s, faster than anyone runs a minute, wherever nothing was measured.
    private static func furthest(_ samples: [Measured], until time: Double) -> Double {
        let before = samples.filter { $0.span.start < time }
        let measured = Coverage(before.map(\.span), joining: 1, until: time)
            .pieces(from: 0, to: time).reduce(0) { $0 + $1.end - $1.start }
        return before.reduce(0) { $0 + $1.amount } + 8 * max(0, time - measured)
    }
}
