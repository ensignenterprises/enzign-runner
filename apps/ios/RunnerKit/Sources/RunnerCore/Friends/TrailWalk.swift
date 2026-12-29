import Foundation

/// Where someone was along a trail during a hike. The trail is public, and the
/// recording is not, so this is what a hike can be shown with.
struct TrailWalk: Equatable, Sendable {
    struct Step: Equatable, Sendable {
        /// Seconds since the start of the hike, pauses left out.
        var time: Double
        /// Meters hiked since the start, off the trail too.
        var distance: Double
        /// Meters along the trail from its first end.
        var meters: Double
        var place: RouteTrack.Place
    }

    /// In order. A new part begins where the hike left the trail for a while.
    let parts: [[Step]]
    let length: Double
    let isLoop: Bool

    /// Meters. GPS is off by some of it in a valley, and the map by the rest.
    private static let near = 40.0
    /// Meters between two places looked at, on the hike and on the trail.
    private static let step = 15.0
    /// Meters off the trail that still count as staying on it.
    private static let detour = 150.0
    private static let choices = 8

    /// Nil when the hike was never on the trail for long. The lines need their
    /// distances and times.
    init?(_ lines: [[RouteTrack.Place]], along trail: Trail) {
        let nodes = Self.even(trail.places)
        guard let origin = nodes.first, let last = nodes.last, last.distance > 0 else { return nil }
        let length = last.distance, isLoop = trail.isLoop
        let flat = Flat(around: origin), spots = Spots(nodes.map { flat.point($0) })

        var seen: [RouteTrack.Place] = [], options: [[(node: Int, cost: Double)]] = []
        for place in Self.thinned(lines) {
            let found = spots.closest(to: flat.point(place), within: Self.near, atMost: Self.choices)
            guard !found.isEmpty else { continue }
            seen.append(place)
            options.append(found.map { ($0.index, ($0.away / 20) * ($0.away / 20)) })
        }
        guard seen.count > 1 else { return nil }

        /// Meters along the trail between two nodes, the short way in a loop.
        func along(_ a: Int, _ b: Int) -> Double {
            let apart = abs(nodes[a].distance - nodes[b].distance)
            return isLoop ? min(apart, length - apart) : apart
        }
        // The cheapest way through all of it. A place where the trail passes
        // twice is decided by what comes before and after.
        var costs = options[0].map(\.cost), from: [[Int]] = [[]]
        for index in 1..<seen.count {
            let walked = max(0, seen[index].distance - seen[index - 1].distance)
            var next: [Double] = [], back: [Int] = []
            for option in options[index] {
                var best = (cost: Double.infinity, at: 0)
                for (at, before) in options[index - 1].enumerated() {
                    // Nobody gets further along than they walked. Less is fine,
                    // because a line on a map cuts corners.
                    let moved = along(before.node, option.node)
                    let cost = costs[at] + max(0, moved - walked * 1.2 - 20) / 10 + max(0, walked - moved - 60) / 100
                    if cost < best.cost { best = (cost, at) }
                }
                next.append(best.cost + option.cost)
                back.append(best.at)
            }
            costs = next
            from.append(back)
        }
        var at = costs.indices.min { costs[$0] < costs[$1] } ?? 0, chosen: [Int] = []
        for index in seen.indices.reversed() {
            chosen.append(options[index][at].node)
            if index > 0 { at = from[index][at] }
        }
        chosen.reverse()

        var parts: [[Step]] = []
        for (index, place) in seen.enumerated() {
            let step = Step(time: place.time, distance: place.distance, meters: Self.meters(of: place, near: chosen[index], on: nodes), place: place)
            // GPS drops out under trees, so a short gap is fine when the steps
            // through it add up. A ride with the clock stopped doesn't.
            let walked = index > 0 ? place.distance - seen[index - 1].distance : .infinity
            if walked <= Self.detour, along(chosen[index - 1], chosen[index]) <= min(Self.detour, walked * 1.2 + 60) {
                parts[parts.count - 1].append(step)
            } else {
                parts.append([step])
            }
        }
        self.init(parts: parts, length: length, isLoop: isLoop)
    }

    init?(parts: [[Step]], length: Double, isLoop: Bool) {
        self.parts = parts.filter { ($0.last?.distance ?? 0) - ($0.first?.distance ?? 0) >= 50 }
        (self.length, self.isLoop) = (length, isLoop)
        guard !self.parts.isEmpty else { return nil }
    }

    /// Meters from each end of the trail where the clock starts and stops, for
    /// everybody. Where someone parked, or lives, is closer to the end than this.
    private static let gate = 60.0

    /// Meters that only come from rounding.
    private static let hair = 0.01

    /// How far along each step is, without falling back to zero after a lap.
    private func far(_ part: [Step]) -> [Double] {
        var far: [Double] = []
        for step in part {
            guard let last = far.last else {
                far.append(step.meters)
                continue
            }
            let moved = (step.meters - last).truncatingRemainder(dividingBy: length)
            far.append(!isLoop ? step.meters : last + (moved > length / 2 ? moved - length : moved < -length / 2 ? moved + length : moved))
        }
        return far
    }

    // MARK: The whole trail

    /// The best time over the whole trail, or nil when no try went all the way.
    /// It is measured between the same two places for everybody, a little inside
    /// of the ends, and scaled to the whole length. So it is an estimate.
    ///
    /// A loop counts in both directions. Any other trail counts from its lower
    /// end to its higher one, unless it is about flat: one person's way down is
    /// no match for another one's way up.
    func bestTime(climb: Double?, descent: Double?) -> Double? {
        let isFlat = abs((climb ?? 0) - (descent ?? 0)) < 30, gate = Self.gate, between = length - 2 * gate
        // On a short trail too much would be missing at the ends.
        guard between >= length * 0.9 else { return nil }
        var best: Double?
        for part in parts {
            let far = far(part)
            for isForward in [true, false] where isForward || isLoop || isFlat {
                let way = isForward ? far : far.map { length - $0 }
                guard let low = way.min(), let high = way.max(), high - low >= between - Self.hair else { continue }
                // Each lap has its own start.
                var starts = [gate]
                if isLoop { starts = stride(from: (low / length).rounded(.down), through: (high / length).rounded(.up), by: 1).map { $0 * length + gate } }
                // A loop can also be begun in the middle, by who comes all the way
                // back to there.
                if isLoop, toEnd(part[0].meters) > Self.gate + Self.hair, high - way[0] >= length - Self.near { starts.append(way[0]) }
                for start in starts {
                    guard let time = Self.time(part, way, from: start, to: start + between), time < best ?? .infinity else { continue }
                    best = time
                }
            }
        }
        return best.map { $0 * length / between }
    }

    /// Seconds from the last moment at one place to the first one at another
    /// that is further on. The best try, when there are more.
    private static func time(_ part: [Step], _ way: [Double], from start: Double, to end: Double) -> Double? {
        var began: Double?, best: Double?
        for index in part.indices.dropFirst() {
            func moment(_ place: Double) -> Double {
                let share = min(1, max(0, (place - way[index - 1]) / (way[index] - way[index - 1])))
                return part[index - 1].time + share * (part[index].time - part[index - 1].time)
            }
            if way[index - 1] <= start + hair, way[index] > start + hair { began = moment(start) }
            if let from = began, way[index - 1] < end - hair, way[index] >= end - hair {
                best = min(best ?? .infinity, moment(end) - from)
                began = nil
            }
        }
        return best
    }

    // MARK: What to show

    /// Meters to the closest end of the trail. A loop has one.
    private func toEnd(_ meters: Double) -> Double { min(meters, length - meters) }

    /// Whether the hike went from an end of the trail to an end. Everybody
    /// starts there, so it says nothing about anyone.
    private var isFromEndToEnd: Bool {
        guard let first = parts.first?.first, let last = parts.last?.last else { return false }
        return toEnd(first.meters) <= Self.gate && toEnd(last.meters) <= Self.gate
    }

    /// Without what would show where the hike really began or ended.
    ///
    /// From one end of the trail to an end, it shows from where everybody's
    /// clock starts: a door can be 45 m from the parking lot. Someone who came
    /// onto the trail in the middle of it may live there, so the hidden areas
    /// count.
    func hiding(_ isHidden: (RouteTrack.Place) -> Bool) -> TrailWalk? {
        guard !isFromEndToEnd else {
            var parts = parts
            parts[0] = fromGate(parts[0])
            parts[parts.count - 1] = Array(fromGate(Array(parts[parts.count - 1].reversed())).reversed())
            return TrailWalk(parts: parts.filter { !$0.isEmpty }, length: length, isLoop: isLoop)
        }
        var shown: [[Step]] = []
        for part in parts {
            shown.append([])
            for step in part {
                if !isHidden(step.place) { shown[shown.count - 1].append(step) } else if shown.last?.isEmpty == false { shown.append([]) }
            }
        }
        return TrailWalk(parts: shown, length: length, isLoop: isLoop)
    }

    /// The steps after leaving the end for the first time, with one exactly at
    /// the gate. Works for the way back in reverse.
    private func fromGate(_ part: [Step]) -> [Step] {
        guard let next = part.firstIndex(where: { toEnd($0.meters) > Self.gate }), next > 0 else { return part.isEmpty || toEnd(part[0].meters) > Self.gate ? part : [] }
        let a = part[next - 1], b = part[next], from = toEnd(a.meters), share = (Self.gate - from) / (toEnd(b.meters) - from)
        let step = Step(
            time: a.time + share * (b.time - a.time), distance: a.distance + share * (b.distance - a.distance),
            meters: b.meters < length / 2 ? Self.gate : length - Self.gate, place: a.place.moved(share, towards: b.place)
        )
        return [step] + part[next...]
    }

    /// Where someone was at each moment, about `count` in all. Evenly in time, so
    /// nothing tells how the recording was cut.
    func moments(atMost count: Int) -> [[(time: Double, meters: Double)]] {
        let all = parts.reduce(0) { $0 + $1[$1.count - 1].time - $1[0].time }, apart = max(10, (all / Double(count)).rounded(.up))
        var before = 0.0
        return parts.map { part in
            let far = far(part), start = part[0].time, end = part[part.count - 1].time
            var moments: [(time: Double, meters: Double)] = [], index = 1
            for time in Array(stride(from: start, to: end, by: apart)) + [end] {
                while index < part.count - 1, part[index].time < time { index += 1 }
                let a = part[index - 1], b = part[index], share = b.time > a.time ? min(1, max(0, (time - a.time) / (b.time - a.time))) : 1
                var meters = far[index - 1] + share * (far[index] - far[index - 1])
                if isLoop { meters = meters.truncatingRemainder(dividingBy: length) + (meters < 0 ? length : 0) }
                moments.append((before + time - start, meters))
            }
            before += end - start
            return moments
        }
    }

    // MARK: Looking

    /// Meters along the trail, between a node and the ones next to it.
    private static func meters(of place: RouteTrack.Place, near node: Int, on nodes: [RouteTrack.Place]) -> Double {
        var best = (meters: nodes[node].distance, away: Double.infinity)
        for start in [node - 1, node] where nodes.indices.contains(start) && nodes.indices.contains(start + 1) {
            let a = nodes[start], b = nodes[start + 1]
            let spot = a.moved(a.share(towards: b, nearestTo: (place.latitude, place.longitude)), towards: b)
            let away = spot.meters(toLatitude: place.latitude, longitude: place.longitude)
            if away < best.away { best = (spot.distance, away) }
        }
        return best.meters
    }

    private static func thinned(_ lines: [[RouteTrack.Place]]) -> [RouteTrack.Place] {
        var kept: [RouteTrack.Place] = []
        for place in lines.joined() where place.distance >= (kept.last?.distance ?? -.infinity) + step { kept.append(place) }
        // The moment of arriving, also after a rest at the top.
        if let last = lines.last?.last, last != kept.last { kept.append(last) }
        return kept
    }

    /// The trail with a place at least every `step` meters.
    private static func even(_ line: [RouteTrack.Place]) -> [RouteTrack.Place] {
        guard let first = line.first else { return [] }
        var even = [first]
        for (a, b) in zip(line, line.dropFirst()) {
            let count = max(1, Int(((b.distance - a.distance) / step).rounded(.up)))
            for part in 1...count { even.append(a.moved(Double(part) / Double(count), towards: b)) }
        }
        return even
    }

    /// Degrees as meters around a place. Good for about a hundred kilometers.
    private struct Flat {
        let origin: RouteTrack.Place, east: Double

        init(around origin: RouteTrack.Place) {
            (self.origin, east) = (origin, RouteTrack.Place.metersPerDegree * cos(origin.latitude * .pi / 180))
        }

        func point(_ place: RouteTrack.Place) -> (x: Double, y: Double) {
            (RouteTrack.Place.across(from: origin.longitude, to: place.longitude) * east, (place.latitude - origin.latitude) * RouteTrack.Place.metersPerDegree)
        }
    }

    /// The nodes of the trail in squares, to find the close ones quickly.
    private struct Spots {
        private struct Square: Hashable { let x: Int, y: Int }

        private let points: [(x: Double, y: Double)]
        private var squares: [Square: [Int]] = [:]

        init(_ points: [(x: Double, y: Double)]) {
            self.points = points
            for (index, point) in points.enumerated() { squares[Self.square(point), default: []].append(index) }
        }

        private static func square(_ point: (x: Double, y: Double)) -> Square {
            // Far away places would leave the range of whole numbers.
            func whole(_ meters: Double) -> Int { Int(max(-1e9, min(1e9, (meters / near).rounded(.down)))) }
            return Square(x: whole(point.x), y: whole(point.y))
        }

        /// The closest node of each time the trail passes by.
        func closest(to point: (x: Double, y: Double), within meters: Double, atMost count: Int) -> [(index: Int, away: Double)] {
            let middle = Self.square(point)
            var close: [(index: Int, away: Double)] = []
            for x in -1...1 {
                for y in -1...1 {
                    for index in squares[Square(x: middle.x + x, y: middle.y + y)] ?? [] {
                        let away = hypot(points[index].x - point.x, points[index].y - point.y)
                        if away <= meters { close.append((index, away)) }
                    }
                }
            }
            close.sort { $0.index < $1.index }
            var passes: [(index: Int, away: Double)] = [], last = -10
            for one in close {
                if one.index - last > 1 { passes.append(one) } else if one.away < passes[passes.count - 1].away { passes[passes.count - 1] = one }
                last = one.index
            }
            return Array(passes.sorted { $0.away < $1.away }.prefix(count))
        }
    }
}

extension Trail {
    /// About how many seconds the whole trail took, pauses left out: once around
    /// a loop, or from the lower end to the higher one. Nil when the hike did
    /// only a part of it.
    public func bestTime(along lines: [[RouteTrack.Place]]) -> Double? {
        TrailWalk(lines, along: self)?.bestTime(climb: climb, descent: descent)
    }
}
