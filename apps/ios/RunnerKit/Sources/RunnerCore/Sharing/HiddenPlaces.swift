/// The circles around the start and finish that nothing shared may enter.
///
/// GPS can begin with an old position, lock on late, drift into place or drop
/// out early, so no single point can be trusted to be the start. Instead, every
/// point from the first steady minute of GPS gets a circle wide enough to reach
/// back to the start from there. If any of those points is right, everything
/// within `distance` of the real start is covered.
///
/// One limit: traveling over 1 km while paused, before GPS locks on or after it
/// drops out, isn't covered.
struct HiddenPlaces {
    /// How far around the real start and finish is always hidden, in meters.
    static let distance = 200.0

    struct Circle {
        let center: RoutePoint
        let radius: Double
    }

    private(set) var circles: [Circle] = []
    /// GPS never held for a minute, so nobody can say where the start was. The
    /// circles are then only the best guess.
    private(set) var isUnknown = false

    init(_ recording: RunRecording, route: [RoutePoint], clock: ActiveClock, key: PrivacyKey) {
        let length = clock.duration
        let samples = clock.active(recording.distance.filter { $0.amount > 0 })
        let backward = samples.map {
            Measured(start: length - $0.span.end, end: length - $0.span.start, amount: $0.amount)
        }
        // Cleaning can keep a wrong point and drop a right one, so use both sets.
        for points in [recording.route.filter(\.isUsable), route] {
            let seen = points.map { point in
                let time = clock.active(point.time)
                return Seen(point: point, time: time, paused: min(max(point.time, 0), recording.elapsed) - time)
            }
            hideStart(seen, samples: samples, length: length, key: key)
            // The finish is the start of the run played backward.
            let paused = max(0, recording.elapsed) - length
            let reversed = seen.map { Seen(point: $0.point, time: length - $0.time, paused: paused - $0.paused) }
            hideStart(reversed, samples: backward, length: length, key: key)
        }
    }

    private struct Seen {
        let point: RoutePoint
        /// Running time and paused time since the start.
        let time: Double
        let paused: Double
    }

    func contains(_ point: RoutePoint) -> Bool {
        isUnknown || circles.contains { $0.center.distance(to: point) <= $0.radius }
    }

    func touches(lineFrom a: RoutePoint, to b: RoutePoint) -> Bool {
        isUnknown || circles.contains { $0.center.distance(toLineFrom: a, to: b) <= $0.radius }
    }

    private mutating func hideStart(
        _ points: [Seen], samples: [Measured], length: Double, key: PrivacyKey
    ) {
        let covered = Coverage(points.map { Span(start: $0.time, end: $0.time) }, joining: 15, until: length)
        let steady = covered.spans.first { $0.end - $0.start >= 60 }
        if steady == nil { isUnknown = true }
        guard let last = steady.map({ $0.start + 60 }) ?? points.map(\.time).min() else { return }
        // 25 m more because the drawn line skips points and can cut a corner.
        let margin = Self.distance + PrivacyKey.shift.upperBound + 25
        for seen in points where seen.time <= last {
            // People walk while paused, but a forgotten pause shouldn't hide everything.
            let walked = min(3 * seen.paused, 1000)
            insert(Circle(
                center: key.center(near: seen.point),
                radius: margin + seen.point.accuracy + Self.furthest(samples, until: seen.time) + walked
            ))
        }
    }

    /// Keeps only circles that aren't inside another one.
    private mutating func insert(_ new: Circle) {
        func isInside(_ a: Circle, _ b: Circle) -> Bool { a.center.distance(to: b.center) + a.radius <= b.radius }
        if circles.contains(where: { isInside(new, $0) }) { return }
        circles.removeAll { isInside($0, new) }
        circles.append(new)
    }

    /// The most someone can have run since the start: a quarter more than was
    /// measured, because steps can read low, and 8 m/s, faster than anyone runs
    /// a minute, wherever nothing was measured.
    private static func furthest(_ samples: [Measured], until time: Double) -> Double {
        let before = samples.filter { $0.span.start < time }
        let measured = Coverage(before.map(\.span), joining: 1, until: time)
            .pieces(from: 0, to: time).reduce(0) { $0 + $1.end - $1.start }
        return 1.25 * before.reduce(0) { $0 + $1.amount } + 8 * max(0, time - measured)
    }
}
