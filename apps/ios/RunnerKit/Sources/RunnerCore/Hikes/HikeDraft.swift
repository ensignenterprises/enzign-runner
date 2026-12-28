import Foundation

/// A hike while someone draws it. They point at places, and it goes along the
/// mapped paths from each to the next, never across open land.
public struct HikeDraft: Sendable {
    /// Meters. As far from a path as tools/trails allows.
    public static let reach = 75.0

    private let network: PathNetwork
    private let ground: GroundHeights?
    /// The way to each place from the one before. The first has only itself.
    private var legs: [[PathNetwork.Stop]] = []

    public init(on network: PathNetwork, ground: GroundHeights? = nil) { (self.network, self.ground) = (network, ground) }

    public var isEmpty: Bool { legs.isEmpty }
    /// Where someone pointed, in order.
    public var stops: [RouteTrack.Place] { legs.compactMap { $0.last.map(network.place) } }

    /// From end to end, along every path.
    public var line: [RouteTrack.Place] {
        Trail.withDistances(legs.enumerated().flatMap { $0.offset == 0 ? $0.element[...] : $0.element.dropFirst() }.map(network.place))
    }

    /// Goes on to the path there. False when there is none, or no way to it.
    public mutating func add(latitude: Double, longitude: Double, within meters: Double = reach) -> Bool {
        guard let stop = network.stop(near: latitude, longitude, within: min(meters, Self.reach)) else { return false }
        guard let last = legs.last?.last else {
            legs = [[stop]]
            return true
        }
        guard stop != last, let way = network.way(from: last, to: stop, limit: 40_000) else { return false }
        legs.append(way.stops)
        return true
    }

    public mutating func undo() { _ = legs.popLast() }

    /// What is drawn so far, measured. Nil while it is too short, or too long
    /// for one hike.
    public func trail(id: String, name: String, area: String? = nil, notes: String? = nil) -> Trail? {
        Trail.measured(id: id, name: name, area: area, notes: notes, line: line, ground: ground)
    }

    // MARK: From a recording

    /// One way through the paths near a recording, as far as it goes.
    private struct Match {
        var stops: [PathNetwork.Stop]
        var meters: Double
    }

    /// Follows a recorded hike along the paths. What was off them is left out,
    /// such as the way from a car or a front door. Returns where the longer
    /// parts that are missing begin.
    public mutating func follow(_ recorded: [[RouteTrack.Place]]) -> [RouteTrack.Place] {
        let samples = Self.evenly(recorded, every: 40)
        var matches: [Match] = [], missing: [(start: RouteTrack.Place, meters: Double)] = [], isMissing = false
        /// The best ways to each of the paths near the last sample.
        var open: [Candidate] = [], last: RouteTrack.Place?
        func finish() {
            if let best = open.min(by: { $0.cost < $1.cost }), best.stops.count > 1 { matches.append(Match(stops: best.stops, meters: best.meters)) }
            open = []
        }
        for sample in samples {
            let near = network.stops(near: sample.latitude, sample.longitude, within: 40).sorted { $0.away < $1.away }.prefix(8)
            var next: [Candidate] = []
            let step = last.map { $0.meters(toLatitude: sample.latitude, longitude: sample.longitude) } ?? 0
            if !open.isEmpty, !near.isEmpty { next = network.follow(open, to: near.map { ($0.stop, $0.away) }, step: step) }
            if next.isEmpty {
                finish()
                next = near.map { Candidate(stops: [$0.stop], meters: 0, cost: Self.cost(ofBeingOff: $0.away)) }
            }
            if near.isEmpty {
                if isMissing { missing[missing.count - 1].meters += step } else { missing.append((sample, 0)) }
            }
            (open, last, isMissing) = (next, sample, near.isEmpty)
        }
        finish()
        legs = Self.joined(matches, on: network).map(cut) ?? []
        return missing.filter { $0.meters >= 80 }.map(\.start)
    }

    struct Candidate {
        var stops: [PathNetwork.Stop]
        var meters: Double
        var cost: Double
    }

    /// GPS is mostly within 12 m.
    static func cost(ofBeingOff meters: Double) -> Double { meters * meters / (2 * 12 * 12) }

    /// Goes from one part to the next along the paths when that is about as
    /// far, and keeps the longest whole otherwise.
    private static func joined(_ matches: [Match], on network: PathNetwork) -> [PathNetwork.Stop]? {
        var wholes: [Match] = []
        for match in matches {
            if let last = wholes.last, let from = last.stops.last, let to = match.stops.first {
                let a = network.place(from), b = network.place(to), straight = a.meters(toLatitude: b.latitude, longitude: b.longitude)
                if let way = network.way(from: from, to: to, limit: max(300, 2 * straight)) {
                    wholes[wholes.count - 1].stops += way.stops.dropFirst() + match.stops.dropFirst()
                    wholes[wholes.count - 1].meters += way.meters + match.meters
                    continue
                }
            }
            wholes.append(match)
        }
        return wholes.max { $0.meters < $1.meters }.map { withoutSpurs($0.stops) }
    }

    /// A few steps into another path and back are GPS error, not a hike.
    private static func withoutSpurs(_ stops: [PathNetwork.Stop]) -> [PathNetwork.Stop] {
        var kept: [PathNetwork.Stop] = [], index = 0
        while index < stops.count {
            // How far it mirrors around this place.
            var reach = 0
            while index - reach - 1 >= 0, index + reach + 1 < stops.count, stops[index - reach - 1] == stops[index + reach + 1] { reach += 1 }
            if (1...2).contains(reach), kept.count >= reach {
                kept.removeLast(reach)
                index += reach
            } else {
                if kept.last != stops[index] { kept.append(stops[index]) }
                index += 1
            }
        }
        return kept
    }

    /// Cuts a way into legs that are each the shortest, as if drawn by hand.
    private func cut(_ stops: [PathNetwork.Stop]) -> [[PathNetwork.Stop]] {
        guard let first = stops.first else { return [] }
        var legs = [[first]], start = 0
        while start < stops.count - 1 {
            var end = start + 1, along = 0.0
            let ahead = Set(stops[(start + 1)...]), away = network.search(from: stops[start], to: ahead, limit: 3000)?.away ?? [:]
            var index = start + 1
            while index < stops.count {
                let a = network.place(stops[index - 1]), b = network.place(stops[index])
                along += a.meters(toLatitude: b.latitude, longitude: b.longitude)
                guard let shortest = away[stops[index]], along - shortest < 2 + along * 0.002 else { break }
                end = index
                index += 1
            }
            legs.append(Array(stops[start...end]))
            start = end
        }
        return legs
    }

    private static func evenly(_ lines: [[RouteTrack.Place]], every meters: Double) -> [RouteTrack.Place] {
        lines.flatMap { line -> [RouteTrack.Place] in
            guard var last = line.first else { return [] }
            var places = [last], left = meters
            for next in line.dropFirst() {
                var length = last.meters(toLatitude: next.latitude, longitude: next.longitude)
                while length >= left, length > 0 {
                    last = last.moved(left / length, towards: next)
                    places.append(last)
                    length -= left
                    left = meters
                }
                left -= length
                last = next
            }
            // The very end, or the hike would stop short of it.
            if left < meters { places.append(last) }
            return places
        }
    }
}

extension PathNetwork {
    /// The best way on to each place, of those that are about as far as the
    /// recording went. Empty when none is.
    func follow(_ open: [HikeDraft.Candidate], to places: [(stop: Int, away: Double)], step: Double) -> [HikeDraft.Candidate] {
        let ends = Set(places.map(\.stop)), limit = 3 * step + 60
        var best: [Int: HikeDraft.Candidate] = [:]
        for candidate in open {
            guard let from = candidate.stops.last, let (away, came) = search(from: from, to: ends, limit: limit) else { continue }
            for place in places {
                guard let meters = away[place.stop] else { continue }
                let cost = candidate.cost + HikeDraft.cost(ofBeingOff: place.away) + abs(meters - step) / 15
                guard cost < best[place.stop]?.cost ?? .infinity else { continue }
                let way = Self.back(from: place.stop, came)
                best[place.stop] = HikeDraft.Candidate(stops: candidate.stops + way.dropFirst(), meters: candidate.meters + meters, cost: cost)
            }
        }
        return Array(best.values)
    }
}
