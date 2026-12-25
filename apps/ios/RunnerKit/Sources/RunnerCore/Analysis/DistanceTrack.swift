/// Distance over running time.
struct DistanceTrack: Sendable {
    let curve: Curve
    /// False when the distance of some part isn't known. Then nothing can be
    /// said about the pace of any part.
    let isMeasured: Bool
    /// Over five minutes with neither distance nor GPS. Nobody knows what
    /// happened there, so it can't be called a rest.
    let unknown: [Span]
    /// How much the measured distance was stretched to match the device's
    /// total. 1 is not at all.
    let stretch: Double

    init(_ recording: RunRecording, route: [RoutePoint], clock: ActiveClock) {
        let samples = clock.active(recording.distance.filter { $0.amount > 0 })
        let lengths = samples.map { $0.span.end - $0.span.start }.sorted()
        let typical = lengths.isEmpty ? .infinity : lengths[lengths.count / 2]
        let sampled = Curve.runningTotal(of: samples, until: clock.duration)
        let traced = Self.traced(route, clock: clock)
        let filled = Self.filled(samples, route: route, traced: traced, clock: clock)
        let seen = samples.map(\.span) + route.map { Span(start: clock.active($0.time), end: clock.active($0.time)) }
        unknown = Coverage(seen, until: clock.duration).gaps(longerThan: Self.longestQuiet, until: clock.duration)

        // The device's own distance beats GPS because it also uses steps, but
        // some devices save it in pieces too long to place hills with.
        var choices: [Curve] = []
        if typical <= 15, let filled { choices.append(filled) }
        choices.append(traced)
        if typical <= 60, let filled { choices.append(filled) }

        var total = recording.totalDistance ?? 0
        if total <= 0 { total = max(sampled.last, traced.last) }
        // Health's total can be the sum of the same incomplete samples.
        if let filled, filled.last > total * 1.03, sampled.last < filled.last { total = filled.last }

        // A curve far from the total is missing part of the run.
        if total > 0, let best = choices.first(where: { abs($0.last / total - 1) <= 0.15 }) {
            stretch = total / best.last
            curve = best.scaled(by: stretch)
            isMeasured = true
        } else {
            var even = Curve()
            even.append(0, 0)
            even.append(clock.duration, total)
            curve = even
            stretch = 1
            isMeasured = false
        }
    }

    /// The device's samples, with the route used where they are missing for
    /// over a minute. Nil when the route can't tell a gap from standing still.
    private static func filled(
        _ samples: [Measured], route: [RoutePoint], traced: Curve, clock: ActiveClock
    ) -> Curve? {
        guard !samples.isEmpty else { return nil }
        let gaps = Coverage(samples.map(\.span), until: clock.duration).gaps(longerThan: 60, until: clock.duration)
        let located = Coverage(
            route.map { Span(start: clock.active($0.time), end: clock.active($0.time)) },
            joining: 60, until: clock.duration
        )
        var all = samples
        for gap in gaps {
            if staysPut(route, during: gap, clock: clock) { continue }
            guard located.covers(from: gap.start, to: gap.end, share: 0.9) else { return nil }
            for start in stride(from: gap.start, to: gap.end, by: 10) {
                let end = min(start + 10, gap.end)
                all.append(Measured(start: start, end: end, amount: traced.value(at: end) - traced.value(at: start)))
            }
        }
        return Curve.runningTotal(of: all, until: clock.duration)
    }

    private static let longestQuiet = 300.0

    /// Whether the route is in one place, give or take GPS wobble, from the
    /// start of a gap to its end. That is a rest, with nothing to fill in.
    private static func staysPut(_ route: [RoutePoint], during gap: Span, clock: ActiveClock) -> Bool {
        func nearest(_ time: Double) -> RoutePoint? {
            route.min { abs(clock.active($0.time) - time) < abs(clock.active($1.time) - time) }
                .flatMap { abs(clock.active($0.time) - time) <= 10 ? $0 : nil }
        }
        guard let before = nearest(gap.start), let after = nearest(gap.end) else { return false }
        let length = gap.end - gap.start
        let inside = route.filter { gap.start < clock.active($0.time) && clock.active($0.time) < gap.end }
        if inside.isEmpty && length > longestQuiet { return false }
        func stays(within meters: Double, or accuracies: Double) -> Bool {
            (inside + [after]).allSatisfy { before.distance(to: $0) <= max(meters, accuracies * $0.accuracy) }
        }
        // Over a long rest GPS wanders further, but it ends up near where it began.
        return stays(within: 20, or: 1)
            || (stays(within: 50, or: 3) && before.distance(to: after) < 0.2 * length)
    }

    /// GPS wobbles even when standing still, so distance counts in steps of
    /// 10 m or the accuracy, whichever is longer.
    private static func traced(_ route: [RoutePoint], clock: ActiveClock) -> Curve {
        var curve = Curve()
        curve.append(0, 0)
        guard var counted = route.first else { return curve }
        var total = 0.0
        // Points since the last counted one, with their distance from it.
        var pending: [(time: Double, away: Double)] = []
        curve.append(clock.active(counted.time), 0)

        /// Adds a step. Within it, distance grows only when a point gets
        /// further away than any before, so a rest inside a step stays flat.
        func count(_ moved: Double, at time: Double) {
            var furthest = 0.0
            for point in pending {
                furthest = min(max(furthest, point.away), moved)
                curve.append(point.time, total + furthest)
            }
            pending = []
            total += moved
            curve.append(time, total)
        }

        for (index, point) in route.enumerated().dropFirst() {
            let previous = route[index - 1]
            if clock.hasPause(from: previous.time, to: point.time) {
                count(counted.distance(to: previous), at: clock.active(previous.time))
                counted = point
                curve.append(clock.active(point.time), total)
                continue
            }
            let moved = counted.distance(to: point)
            if moved >= max(10, point.accuracy) || index == route.count - 1 {
                count(moved, at: clock.active(point.time))
                counted = point
            } else {
                pending.append((clock.active(point.time), moved))
            }
        }
        curve.append(clock.duration, total)
        return curve
    }
}
