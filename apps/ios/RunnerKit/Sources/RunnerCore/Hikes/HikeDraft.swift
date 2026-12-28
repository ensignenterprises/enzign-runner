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
    /// The legs before each change, to take it back.
    private var past: [[[PathNetwork.Stop]]] = []
    /// It comes from a recording, whose ends are hidden. The person can add
    /// them again, so it also grows at its start.
    private var growsBothWays = false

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
        guard let first = legs.first?.first, let last = legs.last?.last else {
            change([[stop]])
            return true
        }
        let onwards = stop == last ? nil : network.way(from: last, to: stop, limit: Self.longest)
        if growsBothWays, stop != first, let back = network.way(from: stop, to: first, limit: Self.longest) {
            let a = network.place(first), b = network.place(last)
            let before = [[stop], back.stops] + legs.dropFirst()
            if a.meters(toLatitude: b.latitude, longitude: b.longitude) < 150 {
                // There and back, so the same place is missing at both ends.
                change(before + [onwards?.stops].compactMap { $0 })
                return true
            }
            if back.meters < onwards?.meters ?? .infinity {
                change(before)
                return true
            }
        }
        guard let onwards else { return false }
        change(legs + [onwards.stops])
        return true
    }

    /// Meters from one place to the next.
    private static let longest = 40_000.0

    private mutating func change(_ new: [[PathNetwork.Stop]]) {
        past.append(legs)
        legs = new
    }

    /// Takes back the last change.
    public mutating func undo() {
        if let before = past.popLast() { legs = before }
    }

    /// A way on from the end, up to the next junction. For people who can't
    /// point at the map.
    public struct Step: Equatable, Identifiable, Sendable {
        fileprivate let way: [PathNetwork.Stop]
        /// The number of the path it sets off on.
        public var id: Int { way.count > 1 ? way[1] : -1 }
        public let meters: Double
        /// Such as "north-east".
        public let direction: String
    }

    public var steps: [Step] {
        guard let last = legs.last?.last else { return [] }
        let from = network.place(last)
        return network.nextJunctions(from: last).sorted { $0.meters < $1.meters }.prefix(6).map { way, meters, towards in
            let to = network.place(towards), names = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
            return Step(way: way, meters: meters, direction: names[Int(((from.heading(to: to) ?? 0) / 45).rounded()) % 8])
        }
    }

    /// What is drawn so far, measured. Nil while it is too short, or too long
    /// for one hike.
    public func trail(id: String, name: String, area: String? = nil, notes: String? = nil) -> Trail? {
        Trail.measured(id: id, name: name, area: area, notes: notes, line: line, ground: ground)
    }

    /// Takes one of the `steps`. False when the drawing has changed since.
    public mutating func go(_ step: Step) -> Bool {
        guard step.way.count > 1, legs.last?.last == step.way.first else { return false }
        change(legs + [step.way])
        return true
    }

    /// The same drawing on a larger map, with every change to take back. Nil
    /// when a part of it isn't there.
    public func moved(to other: HikeDraft) -> HikeDraft? {
        var known: [[PathNetwork.Stop]: [PathNetwork.Stop]] = [:]
        func move(_ legs: [[PathNetwork.Stop]]) -> [[PathNetwork.Stop]]? {
            var moved: [[PathNetwork.Stop]] = []
            for leg in legs {
                guard let way = known[leg] ?? network.moved(leg, to: other.network) else { return nil }
                known[leg] = way
                moved.append(way)
            }
            return moved
        }
        var new = HikeDraft(on: other.network, ground: other.ground)
        guard let legs = move(legs) else { return nil }
        new.legs = legs
        // What was taken back from the drawing long ago may be gone, too.
        for before in past { if let before = move(before) { new.past.append(before) } }
        new.growsBothWays = growsBothWays
        return new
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
    ///
    /// With `hidesEnds`, the lines end where the app hides the start or finish of
    /// a recording. Paths are up to 40 m away, so the hike stays that much
    /// further from them, and the person has to add them on purpose. A hike can
    /// also pass its own start halfway. It then keeps only its longest part,
    /// because the way in between would lead past that door.
    public mutating func follow(_ recorded: [[RouteTrack.Place]], hidesEnds: Bool = false) -> [RouteTrack.Place] {
        let groups = hidesEnds ? Self.apart(recorded).map { $0.map(Self.trimmed) } : [recorded]
        var best: Match?, marks: [RouteTrack.Place] = []
        for group in groups {
            let (whole, missing) = match(group)
            // The way back is as long as the way there, give or take some GPS.
            // A trail goes the way someone set out.
            if let whole, whole.meters > 1.1 * (best?.meters ?? 0) { best = whole }
            if hidesEnds { marks += [group.first { !$0.isEmpty }?.first, group.last { !$0.isEmpty }?.last].compactMap { $0 } }
            marks += missing
        }
        legs = best.map { cut(oneWay($0.stops)) } ?? []
        past = legs.indices.map { Array(legs.prefix($0)) }
        growsBothWays = hidesEnds
        // There and back ends twice in the same place.
        return marks.reduce(into: []) { kept, mark in
            if !kept.contains(where: { $0.meters(toLatitude: mark.latitude, longitude: mark.longitude) < 200 }) { kept.append(mark) }
        }
    }

    /// Lines that go on where the one before ended, such as after a pause, stay
    /// together. A hidden area is wider than that.
    private static func apart(_ lines: [[RouteTrack.Place]]) -> [[[RouteTrack.Place]]] {
        var groups: [[[RouteTrack.Place]]] = [], last: RouteTrack.Place?
        for line in lines {
            guard let first = line.first else { continue }
            if let last, last.meters(toLatitude: first.latitude, longitude: first.longitude) < 60 {
                groups[groups.count - 1].append(line)
            } else {
                groups.append([line])
            }
            last = line.last
        }
        return groups
    }

    private static func trimmed(_ line: [RouteTrack.Place]) -> [RouteTrack.Place] {
        Array(evenly([line], every: 40).dropFirst().dropLast(2))
    }

    /// The paths that go with some lines, and where longer parts are missing.
    private func match(_ recorded: [[RouteTrack.Place]]) -> (whole: Match?, missing: [RouteTrack.Place]) {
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
        return (joined(matches), missing.filter { $0.meters >= 80 }.map(\.start))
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
    private func joined(_ matches: [Match]) -> Match? {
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
        return wholes.max { $0.meters < $1.meters }.map { Match(stops: Self.withoutSpurs($0.stops), meters: $0.meters) }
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

    /// Trails that go there and back are in the list only one way. Keeps the
    /// way out when the rest is the same way again.
    private func oneWay(_ stops: [PathNetwork.Stop]) -> [PathNetwork.Stop] {
        /// How many places before and after one are the same.
        func mirrored(_ turn: Int) -> Int {
            var reach = 0
            while turn - reach > 0, turn + reach + 1 < stops.count, stops[turn - reach - 1] == stops[turn + reach + 1] { reach += 1 }
            return reach
        }
        // Someone who takes a small loop at the top turns around nowhere.
        guard let turn = stops.indices.max(by: { mirrored($0) < mirrored($1) }), mirrored(turn) >= 3 else { return stops }
        let there = Dictionary(stops[...turn].enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
        let back = stops[(turn + 1)...].map { there[$0] }, known = back.compactMap { $0 }
        // The ends can be a little apart, and so can be what GPS makes of them.
        let slack = max(4, turn / 10), backwards = zip(known, known.dropFirst()).count { $0 > $1 }
        guard abs(back.count - turn) <= slack, back.count - known.count <= slack, known.count - 1 - backwards <= slack else { return stops }
        return Array(stops[...turn])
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
