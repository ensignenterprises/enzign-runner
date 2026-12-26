import Foundation

/// Two runs laid next to each other, point by point in order, so laps and the
/// way back can't be mixed up. Only the first and last 100 m may be left over,
/// because nobody starts in exactly the same place.
struct TraceMatch: Sendable {
    /// Where the second run was at one point of the first.
    struct Partner: Equatable, Sendable {
        /// A point of the second run, and how far on to the next one it was.
        var position: Double
        /// Meters between the two ways.
        var away: Double
    }

    /// For each point of the first run. Nil before both had started and after
    /// one had finished.
    let partners: [Partner?]
    /// Meters between the two ways, on average.
    let meanAway: Double
    /// The most meters in a row that the two were further apart than GPS error
    /// explains.
    let longestApart: Double
    /// How far each had run at the same places of the way.
    private let marks: [Mark]
    private let totals: (first: Double, second: Double)

    /// Nobody is still on the same way when they are this many meters off it.
    static let lost = 40.0
    /// GPS can put two runs on one street this far apart, but not for long.
    private static let apart = 30.0
    private static let loose = 5

    /// Nil when one takes so much longer that they can't be laid together.
    init?(_ first: RunTrace, _ second: RunTrace) {
        let own = Way(first, around: first.points.first), other = Way(second, around: first.points.first)
        let a = own.even, b = other.even
        guard a.count > 1, b.count > 1, let pairs = Self.pairs(a, b) else { return nil }

        // Each point goes to the closest place on the other way, near its pair.
        var around = [(low: Int, high: Int)?](repeating: nil, count: a.count)
        var back = [(low: Int, high: Int)?](repeating: nil, count: b.count)
        for (i, j) in pairs {
            around[i] = (min(around[i]?.low ?? j, j), max(around[i]?.high ?? j, j))
            back[j] = (min(back[j]?.low ?? i, i), max(back[j]?.high ?? i, i))
        }
        let there = zip(a, around).map { point, near in near.map { Self.closest(to: point, on: b, near: $0) } }
        let backAgain = zip(b, back).map { point, near in near.map { Self.closest(to: point, on: a, near: $0) } }
        partners = own.points.indices.map { index in
            around[own.closestEven(to: index)].map {
                Self.closest(to: own.points[index], on: other.points, near: other.original($0))
            }
        }
        let known = (there + backAgain).compactMap { $0?.away }
        meanAway = known.reduce(0, +) / Double(max(known.count, 1))
        longestApart = max(Self.longestApart(there, of: a), Self.longestApart(backAgain, of: b))
        marks = there.enumerated().compactMap { index, partner in
            guard let partner, partner.away <= Self.apart else { return nil }
            return Mark(first: own.meters(at: Double(index)), second: other.meters(at: partner.position))
        }
        totals = (first.total, second.total)
    }

    /// Whether both went the same way. Strict, because a wrong match is worse
    /// than a missing one.
    static func isSameWay(_ a: RunTrace, _ b: RunTrace) -> TraceMatch? {
        guard a.isComplete, b.isComplete, hasSameLength(a.length, b.length), let match = TraceMatch(a, b),
              match.meanAway <= 12, match.longestApart <= 60, abs(match.extraMeters) <= 50 else { return nil }
        return match
    }

    /// Two devices can measure one way this differently.
    static func hasSameLength(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= max(60, 0.02 * max(a, b)) }

    // MARK: What only one of them ran

    private struct Mark {
        /// Meters from the start of each run.
        var first: Double
        var second: Double
    }

    /// Meters that the first run covered and the second didn't, or less than
    /// zero the other way around: at the start, at the finish, and where one
    /// turned around earlier. The lengths can't tell on a long run, because two
    /// devices measure one way up to a few percent differently.
    var extraMeters: Double {
        guard let begin = marks.first, let end = marks.last, end.second > begin.second else { return .infinity }
        let scale = (end.first - begin.first) / (end.second - begin.second)
        let ahead = marks.map { $0.first - $0.second * scale }
        func mean(_ values: ArraySlice<Double>) -> Double { values.reduce(0, +) / Double(max(values.count, 1)) }
        // Many places together, because GPS error moves each along the way.
        let atStart = mean(ahead.prefix(10)), atFinish = totals.first - totals.second * scale - mean(ahead.suffix(10))

        // Where one gets ahead of the other within a short piece. What is a bit
        // more or less there can be GPS error.
        var jumps: [(at: Double, meters: Double)] = [], low = 0, middle = 0, high = 0, far = 0
        for mark in marks {
            let at = mark.first
            while marks[low].first < at - 240 { low += 1 }
            while marks[middle].first < at - 80 { middle += 1 }
            while high < marks.count, marks[high].first < at + 80 { high += 1 }
            while far < marks.count, marks[far].first < at + 240 { far += 1 }
            guard middle - low >= 4, far - high >= 4 else { continue }
            let meters = mean(ahead[high..<far]) - mean(ahead[low..<middle])
            if abs(meters) > 30 { jumps.append((at, meters)) }
        }
        var between = 0.0
        while let largest = jumps.max(by: { abs($0.meters) < abs($1.meters) }) {
            between += largest.meters
            jumps.removeAll { abs($0.at - largest.at) < 320 }
        }
        return atStart + between + atFinish
    }

    // MARK: The best order

    private typealias Flat = SIMD2<Double>

    /// The points of a run, and the same way with a point every 20 m. Each stop
    /// adds points, so two runs would get out of step at every traffic light.
    private struct Way {
        let points: [Flat]
        private(set) var even: [Flat] = []
        /// Which of `points` each even one is, or how far on to the next one.
        private var positions: [Double] = []
        private let distances: [Double]

        init(_ trace: RunTrace, around center: RunTrace.Point?) {
            points = TraceMatch.flat(trace.points, around: center)
            distances = trace.points.map(\.distance)
            guard let first = distances.first, let last = distances.last else { return }
            even = [points[0]]
            positions = [0]
            var next = first + RunTrace.step
            for index in points.indices.dropLast() where distances[index + 1] > distances[index] {
                while next <= distances[index + 1] + 0.001 {
                    let share = (next - distances[index]) / (distances[index + 1] - distances[index])
                    even.append(points[index] + (points[index + 1] - points[index]) * share)
                    positions.append(Double(index) + share)
                    next += RunTrace.step
                }
            }
            // What is left is shorter.
            if last - (next - RunTrace.step) > 1 {
                even.append(points[points.count - 1])
                positions.append(Double(points.count - 1))
            }
        }

        func closestEven(to index: Int) -> Int {
            min(even.count - 1, max(0, Int(((distances[index] - distances[0]) / RunTrace.step).rounded())))
        }

        /// Some of the even points as original ones, with the ones around them.
        func original(_ part: (low: Int, high: Int)) -> (low: Int, high: Int) {
            (Int(positions[part.low]), Int(positions[part.high].rounded(.up)))
        }

        /// Meters from the start of the run at an even point, or on the way to
        /// the next one.
        func meters(at position: Double) -> Double {
            let low = min(Int(position), even.count - 1), high = min(low + 1, even.count - 1)
            func meters(_ index: Int) -> Double {
                index == even.count - 1 ? distances[distances.count - 1] : distances[0] + Double(index) * RunTrace.step
            }
            return meters(low) + (meters(high) - meters(low)) * (position - Double(low))
        }
    }

    /// Meters east and north of one place.
    private static func flat(_ points: [RunTrace.Point], around center: RunTrace.Point?) -> [Flat] {
        guard let center else { return [] }
        let north = RouteTrack.Place.metersPerDegree, east = north * cos(center.latitude * .pi / 180)
        return points.map {
            Flat(RouteTrack.Place.across(from: center.longitude, to: $0.longitude) * east, ($0.latitude - center.latitude) * north)
        }
    }

    /// Dynamic time warping: of all ways to walk along both in step, the one
    /// with the least distance between them.
    private static func pairs(_ a: [Flat], _ b: [Flat]) -> [(Int, Int)]? {
        let slope = Double(b.count - 1) / Double(a.count - 1)
        // Later in the run the two can be this many points out of step.
        let reach = max(12, Int(0.04 * Double(max(a.count, b.count)))) + loose, width = 2 * reach + 1
        guard abs(a.count - b.count) <= reach else { return nil }
        /// A point that is skipped at either end costs as much as one 30 m away.
        let skip = 900.0
        func first(_ i: Int) -> Int { Int((Double(i) * slope).rounded()) - reach }

        var costs = [Double](repeating: .infinity, count: width), before = costs
        var steps = [UInt8](repeating: 0, count: a.count * width)
        var best: (cost: Double, i: Int, j: Int)?
        for i in a.indices {
            swap(&costs, &before)
            let low = first(i), shift = i > 0 ? low - first(i - 1) : 0
            func above(_ column: Int) -> Double { column >= 0 && column < width ? before[column] : .infinity }
            for column in 0..<width {
                let j = low + column
                guard b.indices.contains(j) else {
                    costs[column] = .infinity
                    continue
                }
                // 1: only `a` went on, 2: only `b`, 3: both, 0: starts here.
                var cost = Double.infinity, step: UInt8 = 0
                if j == 0 && i <= loose || i == 0 && j <= loose { cost = Double(i + j) * skip }
                if i > 0 {
                    let up = above(column + shift), across = above(column + shift - 1)
                    if up < cost { (cost, step) = (up, 1) }
                    if across <= cost { (cost, step) = (across, 3) }
                }
                if column > 0, costs[column - 1] < cost { (cost, step) = (costs[column - 1], 2) }
                let away = a[i] - b[j]
                costs[column] = cost + (away * away).sum()
                steps[i * width + column] = step
                let left = (a.count - 1 - i, b.count - 1 - j)
                if left.0 == 0 && left.1 <= loose || left.1 == 0 && left.0 <= loose {
                    let whole = costs[column] + Double(left.0 + left.1) * skip
                    if whole < best?.cost ?? .infinity { best = (whole, i, j) }
                }
            }
        }
        guard let best else { return nil }
        var i = best.i, j = best.j, pairs = [(i, j)]
        while true {
            switch steps[i * width + j - first(i)] {
            case 1: i -= 1
            case 2: j -= 1
            case 3: (i, j) = (i - 1, j - 1)
            default: return pairs.reversed()
            }
            pairs.append((i, j))
        }
    }

    // MARK: How far apart

    private static func closest(to point: Flat, on line: [Flat], near: (low: Int, high: Int)) -> Partner {
        var best = Partner(position: Double(near.low), away: .infinity)
        for index in max(0, near.low - 1)..<min(line.count - 1, near.high + 1) {
            let (share, away) = Self.closest(to: point, from: line[index], to: line[index + 1])
            if away < best.away { best = Partner(position: Double(index) + share, away: away) }
        }
        return best
    }

    private static func closest(to point: Flat, from a: Flat, to b: Flat) -> (share: Double, away: Double) {
        let line = b - a, length = (line * line).sum()
        let share = length > 0 ? min(1, max(0, (line * (point - a)).sum() / length)) : 0
        let away = point - (a + line * share)
        return (share, (away * away).sum().squareRoot())
    }

    private static func longestApart(_ partners: [Partner?], of line: [Flat]) -> Double {
        var longest = 0.0, start: Int?
        for (index, partner) in partners.enumerated() {
            guard let partner, partner.away > apart else {
                start = nil
                continue
            }
            let from = start ?? index
            start = from
            // One point alone stands for the way to and from it.
            let steps = zip(line[from...index], line[from...index].dropFirst())
            longest = max(longest, steps.reduce(RunTrace.step) { sum, step in
                let moved = step.1 - step.0
                return sum + (moved * moved).sum().squareRoot()
            })
        }
        return longest
    }
}
