import Foundation

/// Earlier runs next to the one that is played back. Everyone starts together,
/// and runs are lined up by their place along the way, because each GPS
/// measures its own distance. The places it gives are real ones, so never
/// share them.
public struct Race: Sendable {
    public struct Rival: Identifiable, Equatable, Sendable {
        public let attempt: Attempt
        /// Seconds since the start when it reached each point of the run that
        /// is played. Nil where it went another way or nobody knows.
        let times: [Double?]

        public var id: UUID { attempt.run }
    }

    /// Where one rival is at a moment of the replay.
    public struct Position: Identifiable, Equatable, Sendable {
        public let attempt: Attempt
        /// Nil while it is off the route, or in a part of the route that is hidden.
        public let place: RouteTrack.Place?
        /// Seconds the played run is ahead. Less than zero when it is behind,
        /// and nil where the rival went another way.
        public let gap: Double?

        public var id: UUID { attempt.run }
    }

    /// The running time of the played run when the clocks start and when it is
    /// over: the whole run, or one hill.
    public let start: Double
    public let end: Double
    /// In the order given.
    public let rivals: [Rival]
    /// Meters and seconds of the points of the played run.
    private let distances: [Double]
    private let clocks: [Double]
    /// Where the way to the next point isn't known.
    private let gaps: [Bool]

    /// Nil when no rival can be compared.
    init?(_ run: RunAnalysis, on track: RouteTrack, during part: Attempt? = nil, against others: [(attempt: Attempt, trace: RunTrace)]) {
        guard let whole = RunTrace(track, run), let own = part.map({ whole.part(of: $0) }) ?? whole else { return nil }
        let first = part == nil ? 0 : own.points[0].time
        start = first
        end = part == nil ? run.total.time : own.points[own.points.count - 1].time
        distances = own.points.map(\.distance)
        clocks = own.points.map { $0.time - first }
        gaps = Self.gaps(in: own.points)
        rivals = others.compactMap { attempt, trace in
            guard let other = part == nil ? trace : trace.part(of: attempt), let match = TraceMatch(own, other) else { return nil }
            let times = Self.times(match, on: other.points, from: part == nil ? 0 : other.points[0].time)
            // Somewhere on the way it has to be the same way.
            return times.count { $0 != nil } * 2 >= times.count ? Rival(attempt: attempt, times: times) : nil
        }
        guard !rivals.isEmpty else { return nil }
    }

    /// Pass the track on the screen, so what is hidden there stays hidden here.
    public func positions(at moment: RunReplay.Moment, on track: RouteTrack) -> [Position] {
        let clock = min(max(moment.time, start), end) - start
        return rivals.map { rival in
            Position(
                attempt: rival.attempt, place: distance(of: rival, at: clock).flatMap(track.place),
                gap: gap(to: rival, at: moment.distance, clock: clock)
            )
        }
    }

    private func gap(to rival: Rival, at distance: Double, clock: Double) -> Double? {
        guard let last = rival.times.lastIndex(where: { $0 != nil }), let final = rival.times[last] else { return nil }
        // Everyone starts together, also those with a start a few meters away.
        if clock == 0, let first = rival.times.lazy.compactMap({ $0 }).first, first <= Self.late { return 0 }
        // Someone who finished a bit earlier stays as far ahead as they were.
        if distance >= distances[last] { return final - (last == distances.count - 1 ? clock : clocks[last]) }
        let next = Self.firstIndex(in: distances, above: distance)
        guard next > 0, !gaps[next - 1], let a = rival.times[next - 1], let b = rival.times[next] else { return nil }
        let width = distances[next] - distances[next - 1]
        return a + (width > 0 ? (b - a) * (distance - distances[next - 1]) / width : 0) - clock
    }

    /// How far along the played run a rival was by then.
    private func distance(of rival: Rival, at clock: Double) -> Double? {
        let known = rival.times.indices.filter { rival.times[$0] != nil }
        guard let first = known.first, let last = known.last, let begins = rival.times[first], let ends = rival.times[last] else { return nil }
        if clock <= begins { return begins <= Self.late ? distances[first] : nil }
        if clock >= ends { return distances[last] }
        guard let index = known.last(where: { rival.times[$0] ?? .infinity <= clock }), !gaps[index],
              let a = rival.times[index], let b = rival.times[index + 1] else { return nil }
        return distances[index] + (b > a ? (distances[index + 1] - distances[index]) * (clock - a) / (b - a) : 0)
    }

    /// Seconds. Someone who turns up later wasn't at the start.
    private static let late = 30.0

    // MARK: Lining up

    private static func times(_ match: TraceMatch, on points: [RunTrace.Point], from start: Double) -> [Double?] {
        let gaps = gaps(in: points), distances = points.map(\.distance)
        let raw = match.partners.map { partner -> Double? in
            guard let partner, partner.away <= TraceMatch.lost else { return nil }
            let low = min(Int(partner.position), points.count - 2), share = partner.position - Double(low)
            guard !gaps[low] || share < 0.01 || share > 0.99 else { return nil }
            return distances[low] + (distances[low + 1] - distances[low]) * share
        }
        func time(at meters: Double) -> Double {
            let next = max(1, firstIndex(in: distances, above: meters)), width = distances[next] - distances[next - 1]
            let share = width > 0 ? min(1, max(0, (meters - distances[next - 1]) / width)) : 1
            return points[next - 1].time + (points[next].time - points[next - 1].time) * share - start
        }
        // GPS error moves each point a few meters along the way, so take the
        // middle of the two before and after it. Not of their times: standing
        // still in one place would count before and after it too.
        var furthest = 0.0
        return raw.indices.map { index in
            guard raw[index] != nil else { return nil }
            var reach = min(2, index, raw.count - 1 - index)
            while (index - reach...index + reach).contains(where: { raw[$0] == nil }) { reach -= 1 }
            furthest = max(furthest, raw[index - reach...index + reach].compactMap { $0 }.reduce(0, +) / Double(2 * reach + 1))
            return time(at: furthest)
        }
    }

    private static func gaps(in points: [RunTrace.Point]) -> [Bool] {
        zip(points, points.dropFirst()).map { $0.isUnknown(to: $1) } + [false]
    }

    private static func firstIndex(in values: [Double], above target: Double) -> Int {
        var low = 0, high = values.count
        while low < high {
            let middle = (low + high) / 2
            if values[middle] > target { high = middle } else { low = middle + 1 }
        }
        return min(low, values.count - 1)
    }
}

extension RunTrace {
    /// The part of the run that an attempt on a hill covers.
    fileprivate func part(of attempt: Attempt) -> RunTrace? {
        let points = part(from: attempt.start, to: attempt.end)
        return points.count > 1 ? RunTrace(points: points, total: total, climbs: []) : nil
    }
}
