/// The fastest a run or hike covered one distance.
public struct BestEffort: Codable, Hashable, Sendable {
    /// 400 m, 1 km, 1 mile, 5 km, 10 km, half marathon and marathon. Only these
    /// make a run stand out. With more, nearly every run would hold a record.
    public static let mainDistances = [400, 1000, 1609.344, 5000, 10_000, 21_097.5, 42_195]
    /// The distances records are kept for.
    public static let distances = (mainDistances + [500, 2000, 3000]).sorted()
    /// Fewer for hikes, where a short stretch says little.
    public static let hikeDistances = mainDistances.filter { $0 >= 1000 }

    /// Meters.
    public var distance: Double
    /// Seconds on the clock. Pauses and rests count, as they do in a race.
    public var time: Double
    /// Where it began, in meters from the start of the run.
    public var start: Double

    public var end: Double { start + distance }
    public var speed: Double { distance / time }
}

extension RunAnalysis {
    /// The best effort for each distance the run or hike is long enough for.
    /// Leaves out what can't be trusted, because one false record is worse than
    /// a missing one: treadmills, stretched distances, drops that are steep or
    /// unknown, and any part at a speed nobody runs or hikes.
    ///
    /// Without distances, it takes the ones records are kept for.
    public func bestEfforts(over distances: [Double]? = nil) -> [BestEffort] {
        guard !isIndoor, tracks.canPlaceDistance, let elevation = tracks.elevation,
              abs(tracks.distanceStretch - 1) <= 0.03 else { return [] }
        let clock = RaceClock(tracks, activity: activity)
        return (distances ?? (activity == .hike ? BestEffort.hikeDistances : BestEffort.distances)).compactMap { distance in
            // A run saved as 4.99 km isn't a 5 km.
            guard distance > 0, distance <= total.distance + 0.01 else { return nil }
            var best: BestEffort?
            for start in clock.starts(for: distance) {
                let end = start + distance, time = clock.time(from: start, to: end)
                // Losing over 1% of the distance in height is a real help.
                guard time < best?.time ?? .infinity, !clock.isTooFast(from: start, to: end),
                      elevation.height(at: start) - elevation.height(at: end) <= 0.01 * distance
                else { continue }
                best = BestEffort(distance: distance, time: time, start: start)
            }
            return best
        }
    }

    /// Whether a kilometer or more was faster than anyone runs or hikes, such as
    /// the drive home. Nil when only the total distance is known.
    var hasRide: Bool? {
        tracks.canPlaceDistance ? RaceClock(tracks, activity: activity).hasRide : nil
    }

    /// The part of the run where an effort was.
    public func stretch(of effort: BestEffort) -> Stretch {
        tracks.stretch(from: effort.start, to: min(effort.end, total.end))
    }
}

/// Distance against the time on the clock, with pauses put back in.
private struct RaceClock {
    private let times: [Double]
    private let meters: [Double]
    /// Where it moved faster than anyone can, such as in a car.
    private var tooFast: [Span] = []

    /// Just over the speed of the men's world record, in meters per second. The
    /// first one is a sprinter's top speed, and catches a jump in the distance.
    private static let limits: [(meters: Double, speed: Double)] = [
        (20, 12.5), (100, 10.5), (200, 10.5), (400, 9.3), (1000, 7.6), (1609, 7.25),
        (5000, 6.65), (10_000, 6.4), (21_097, 6.2), (42_195, 5.9),
    ]

    init(_ tracks: Tracks, activity: Activity) {
        var times: [Double] = [], meters: [Double] = [], paused = 0.0
        var pauses = tracks.pauses[...]
        for (time, distance) in zip(tracks.distance.x, tracks.distance.y) {
            while let pause = pauses.first, pause.at <= time {
                let there = tracks.distance.value(at: pause.at)
                times += [pause.at + paused, pause.at + paused + pause.length]
                meters += [there, there]
                paused += pause.length
                pauses.removeFirst()
            }
            times.append(time + paused)
            meters.append(distance)
        }
        self.times = times
        self.meters = meters

        // Each length has its own limit. A car in slow traffic is no faster
        // than a sprinter, but nobody sprints for a kilometer. Half of a running
        // record is still faster than any hike, and slower than most drives home.
        for (length, record) in Self.limits {
            let speed = activity == .hike ? record / 2 : record
            for start in stride(from: 0, through: (meters.last ?? 0) - length, by: min(20, length / 4)) where
                time(from: start, to: start + length) * speed < length {
                if let last = tooFast.last, last.start <= start, start <= last.end {
                    tooFast[tooFast.count - 1].end = max(last.end, start + length)
                } else {
                    tooFast.append(Span(start: start, end: start + length))
                }
            }
        }
    }

    /// Between two readings the pace is even, so the fastest stretch starts or
    /// ends on a reading.
    func starts(for distance: Double) -> [Double] {
        guard let last = meters.last else { return [] }
        return (meters + meters.map { max(0, $0 - distance) }).filter { $0 + distance <= last + 0.01 }
    }

    /// From leaving one place to reaching another. Standing still at either
    /// end isn't part of the effort.
    func time(from start: Double, to end: Double) -> Double {
        reached(end) - left(start)
    }

    var hasRide: Bool { tooFast.contains { $0.end - $0.start >= 1000 } }

    func isTooFast(from start: Double, to end: Double) -> Bool {
        tooFast.contains { $0.start < end && $0.end > start }
    }

    /// The first moment at a distance.
    private func reached(_ distance: Double) -> Double {
        // Standing around after the finish isn't part of getting there.
        let distance = min(distance, meters.last ?? 0)
        let index = firstIndex { $0 >= distance }
        guard index > 0 else { return times.first ?? 0 }
        guard index < meters.count else { return times.last ?? 0 }
        return between(index - 1, index, at: distance)
    }

    /// The last moment at a distance.
    private func left(_ distance: Double) -> Double {
        let index = firstIndex { $0 > distance }
        guard index > 0 else { return times.first ?? 0 }
        guard index < meters.count else { return times.last ?? 0 }
        return between(index - 1, index, at: distance)
    }

    private func between(_ low: Int, _ high: Int, at distance: Double) -> Double {
        let width = meters[high] - meters[low]
        guard width > 0 else { return times[high] }
        return times[low] + (times[high] - times[low]) * (distance - meters[low]) / width
    }

    private func firstIndex(where matches: (Double) -> Bool) -> Int {
        var low = 0, high = meters.count
        while low < high {
            let middle = (low + high) / 2
            if matches(meters[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
