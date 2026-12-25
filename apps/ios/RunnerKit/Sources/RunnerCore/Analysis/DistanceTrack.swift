/// Distance over running time.
struct DistanceTrack: Sendable {
    let curve: Curve
    /// False when only the total is known. Then nothing can be said about the
    /// pace of any part.
    let isMeasured: Bool

    init(_ recording: RunRecording, route: [RoutePoint], clock: ActiveClock) {
        let samples = recording.distance.filter { $0.amount > 0 }
        let lengths = samples.map { $0.span.end - $0.span.start }.sorted()
        let typical = lengths.isEmpty ? .infinity : lengths[lengths.count / 2]
        let sampled = Curve.runningTotal(of: clock.active(samples), until: clock.duration)
        let traced = Self.traced(route, clock: clock)

        // The device's own distance beats GPS because it also uses steps, but
        // some devices save it in pieces too long to place hills with.
        var choices: [Curve] = []
        if typical <= 15 { choices.append(sampled) }
        choices.append(traced)
        if typical <= 60 { choices.append(sampled) }

        let reported = recording.totalDistance ?? 0
        let total = reported > 0 ? reported : (sampled.last > 0 ? sampled.last : traced.last)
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

    private static func traced(_ route: [RoutePoint], clock: ActiveClock) -> Curve {
        var curve = Curve()
        curve.append(0, 0)
        var total = 0.0
        for (previous, point) in zip(route, route.dropFirst()) {
            if !clock.hasPause(from: previous.time, to: point.time) {
                curve.append(clock.active(previous.time), total)
                total += previous.distance(to: point)
            }
            curve.append(clock.active(point.time), total)
        }
        curve.append(clock.duration, total)
        return curve
    }
}
