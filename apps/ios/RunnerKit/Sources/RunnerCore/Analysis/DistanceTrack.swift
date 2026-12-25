/// Distance over running time.
struct DistanceTrack: Sendable {
    let curve: Curve
    /// False when the distance of some part isn't known. Then nothing can be
    /// said about the pace of any part.
    let isMeasured: Bool

    init(_ recording: RunRecording, route: [RoutePoint], clock: ActiveClock) {
        let samples = clock.active(recording.distance.filter { $0.amount > 0 })
        let lengths = samples.map { $0.span.end - $0.span.start }.sorted()
        let typical = lengths.isEmpty ? .infinity : lengths[lengths.count / 2]
        let sampled = Curve.runningTotal(of: samples, until: clock.duration)
        let traced = Self.traced(route, clock: clock)
        let filled = Self.filled(samples, route: route, traced: traced, clock: clock)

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
            curve = best.scaled(by: total / best.last)
            isMeasured = true
        } else {
            var even = Curve()
            even.append(0, 0)
            even.append(clock.duration, total)
            curve = even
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
            guard located.covers(from: gap.start, to: gap.end, share: 0.9) else { return nil }
            let inside = route.filter { (gap.start...gap.end).contains(clock.active($0.time)) }
            // Staying within GPS wobble is a rest, so there is nothing to fill in.
            guard let first = inside.first,
                  inside.contains(where: { first.distance(to: $0) > max(20, $0.accuracy) }) else { continue }
            for start in stride(from: gap.start, to: gap.end, by: 10) {
                let end = min(start + 10, gap.end)
                all.append(Measured(start: start, end: end, amount: traced.value(at: end) - traced.value(at: start)))
            }
        }
        return Curve.runningTotal(of: all, until: clock.duration)
    }

    /// GPS wobbles even when standing still, so distance counts in steps of
    /// 10 m or the accuracy, whichever is longer.
    private static func traced(_ route: [RoutePoint], clock: ActiveClock) -> Curve {
        var curve = Curve()
        curve.append(0, 0)
        guard var counted = route.first else { return curve }
        var total = 0.0
        curve.append(clock.active(counted.time), 0)
        for (index, point) in route.enumerated().dropFirst() {
            let previous = route[index - 1]
            if clock.hasPause(from: previous.time, to: point.time) {
                total += counted.distance(to: previous)
                curve.append(clock.active(previous.time), total)
                counted = point
                curve.append(clock.active(point.time), total)
                continue
            }
            let moved = counted.distance(to: point)
            if moved >= max(10, point.accuracy) || index == route.count - 1 {
                total += moved
                curve.append(clock.active(point.time), total)
                counted = point
            }
        }
        curve.append(clock.duration, total)
        return curve
    }
}
