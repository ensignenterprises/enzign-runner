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

    /// Nobody is still on the same way when they are this many meters off it.
    static let lost = 40.0
    /// GPS can put two runs on one street this far apart, but not for long.
    private static let apart = 30.0
    private static let loose = 5

    /// Nil when one takes so much longer that they can't be laid together.
    init?(_ first: RunTrace, _ second: RunTrace) {
        let a = Self.flat(first.points, around: first.points.first)
        let b = Self.flat(second.points, around: first.points.first)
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
        partners = there
        let known = (there + backAgain).compactMap { $0?.away }
        meanAway = known.reduce(0, +) / Double(max(known.count, 1))
        longestApart = max(Self.longestApart(there, of: a), Self.longestApart(backAgain, of: b))
    }

    /// Whether both went the same way. Strict, because a wrong match is worse
    /// than a missing one.
    static func isSameWay(_ a: RunTrace, _ b: RunTrace) -> TraceMatch? {
        guard a.isComplete, b.isComplete, hasSameLength(a.length, b.length), let match = TraceMatch(a, b),
              match.meanAway <= 12, match.longestApart <= 60 else { return nil }
        return match
    }

    static func hasSameLength(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= max(60, 0.02 * max(a, b)) }

    // MARK: The best order

    private typealias Flat = SIMD2<Double>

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
