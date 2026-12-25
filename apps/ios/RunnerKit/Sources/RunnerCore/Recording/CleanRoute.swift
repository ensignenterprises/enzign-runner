extension RunRecording {
    /// The route without paused points, inaccurate points and GPS jumps.
    func cleanRoute(_ clock: ActiveClock) -> [RoutePoint] {
        let points = route
            .filter { $0.isUsable && $0.time >= 0 && $0.time <= elapsed && !clock.isPaused(at: $0.time) }
            .sorted { $0.time < $1.time }
        // Someone may really move far during a pause, so each part stands alone.
        let parts = Dictionary(grouping: points) { point in clock.pauses.count { $0.end <= point.time } }
        return parts.keys.sorted().flatMap { Self.withoutJumps(parts[$0] ?? []) }
    }

    /// Sorts points into chains a person could have moved along and keeps the
    /// longest. Any point can be the wrong one, including the first.
    private static func withoutJumps(_ points: [RoutePoint]) -> [RoutePoint] {
        var chains: [[RoutePoint]] = []
        for point in points {
            let reachable = chains.indices.filter { index in
                guard let last = chains[index].last else { return false }
                let seconds = point.time - last.time
                // Nobody runs faster than 12 m/s.
                return seconds > 0 && last.distance(to: point) <= 12 * seconds
            }
            if let best = reachable.max(by: { chains[$0].count < chains[$1].count }) {
                chains[best].append(point)
                continue
            }
            if chains.count == 8, let smallest = chains.indices.min(by: { chains[$0].count < chains[$1].count }) {
                chains.remove(at: smallest)
            }
            chains.append([point])
        }
        return chains.max { $0.count < $1.count } ?? []
    }
}
