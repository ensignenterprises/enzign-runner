import Foundation

/// The way a run went, with a point every 20 m, for finding runs that went the
/// same way. Unlike `LightRoute`, GPS wobble is averaged out, because a hill is
/// timed by when a run crossed two lines. It holds real coordinates, so it must
/// never be shared.
struct RunTrace: Equatable, Sendable {
    /// Meters between two points.
    static let step = 20.0

    struct Point: Equatable, Sendable {
        var latitude: Double
        var longitude: Double
        /// Meters from the start of the run, by the device's own distance.
        var distance: Double
        /// Running seconds, pauses left out.
        var time: Double
        var heartRate: Double?
        /// Comes after a pause or a GPS gap.
        var isAfterGap = false
    }

    /// An uphill part that is big enough to be a hill of its own.
    struct Climb: Codable, Equatable, Sendable {
        /// Meters from the start of the run.
        var start: Double
        var end: Double
        /// Meters gained.
        var gain: Double

        static let shortest = 300.0, lowest = 15.0, gentlest = 0.03

        var isHill: Bool { end - start >= Self.shortest && gain >= max(Self.lowest, Self.gentlest * (end - start)) }
    }

    let points: [Point]
    /// Meters by the device, also where GPS had no position.
    let total: Double
    let climbs: [Climb]

    init(points: [Point], total: Double, climbs: [Climb]) {
        self.points = points
        self.total = total
        self.climbs = climbs
    }

    /// Nil when it isn't known when the run was where.
    init?(_ track: RouteTrack, _ run: RunAnalysis) {
        guard run.tracks.canPlaceDistance else { return nil }
        var points: [Point] = []
        for line in track.lines {
            var part = Self.evenlySpaced(Self.steadied(line))
            if !points.isEmpty { part[0].isAfterGap = true }
            for index in part.indices where !run.points.isEmpty {
                let reading = min(max(Int((part[index].distance / Elevation.step).rounded()), 0), run.points.count - 1)
                part[index].heartRate = run.points[reading].heartRate
            }
            points += part
        }
        guard points.count > 1 else { return nil }
        let way = RunTrace(points: points, total: run.total.end, climbs: [])
        self.init(points: points, total: run.total.end, climbs: Self.climbs(of: run, on: way))
    }

    private static func climbs(of run: RunAnalysis, on way: RunTrace) -> [Climb] {
        guard let elevation = run.tracks.elevation else { return [] }
        // Runs begin and end a few meters apart, so a line right there would
        // miss some of them.
        let first = 40.0, last = run.total.end - 40
        return run.sections.filter { $0.terrain == .uphill }.compactMap { section in
            // A flat bit after the top can already be the way back.
            var start = max(section.stretch.start, first), end = min(section.stretch.end, last)
            let foot = elevation.height(at: start), top = elevation.height(at: end)
            while start < end, elevation.height(at: start) <= foot + 0.5 { start += 10 }
            while end > start, elevation.height(at: end) >= top - 0.5 { end -= 10 }
            guard let clearStart = way.clearOfTurn(near: start, by: 10), let clearEnd = way.clearOfTurn(near: end, by: -10),
                  clearEnd > clearStart else { return nil }
            (start, end) = (clearStart, clearEnd)
            let climb = Climb(start: start, end: end, gain: elevation.height(at: end) - elevation.height(at: start))
            return climb.isHill ? climb : nil
        }
    }

    /// The closest place, in steps of some meters, where the way is straight,
    /// or the straightest one within 100 m. Whoever turns around at the top does
    /// so somewhere else each time, so a line there would miss most of them, and
    /// one across a corner would miss those who come from another street. Nil
    /// when all of it is turns.
    private func clearOfTurn(near meters: Double, by step: Double) -> Double? {
        var best: (place: Double, share: Double)?
        for place in (0...10).map({ meters + Double($0) * step }) {
            let around = part(from: place - 55, to: place + 55)
            guard let a = around.first, let b = around.last, b.distance > a.distance else { continue }
            let share = a.meters(to: b) / (b.distance - a.distance)
            if share >= 0.9 { return place }
            if share > best?.share ?? 0.66 { best = (place, share) }
        }
        return best?.place
    }

    /// Each place becomes the middle of the 8 seconds before and after it. Near
    /// the ends of a line it is less, by the same amount on both sides.
    private static func steadied(_ line: [RouteTrack.Place]) -> [RouteTrack.Place] {
        guard let first = line.first, let last = line.last else { return line }
        var low = 0, high = 0
        return line.map { place in
            let reach = min(8, place.time - first.time, last.time - place.time) + 0.001
            while line[low].time < place.time - reach { low += 1 }
            while high + 1 < line.count, line[high + 1].time <= place.time + reach { high += 1 }
            let near = line[low...high], count = Double(near.count)
            func mean(_ value: (RouteTrack.Place) -> Double) -> Double { near.reduce(0) { $0 + value($1) } / count }
            return RouteTrack.Place(
                latitude: mean(\.latitude),
                longitude: place.longitude + mean { RouteTrack.Place.across(from: place.longitude, to: $0.longitude) },
                distance: mean(\.distance), time: mean(\.time)
            )
        }
    }

    private static func evenlySpaced(_ line: [RouteTrack.Place]) -> [Point] {
        guard let first = line.first, let last = line.last else { return [] }
        var places = [first], next = first.distance + step
        for (a, b) in zip(line, line.dropFirst()) where b.distance > a.distance {
            while next <= b.distance {
                places.append(a.moved((next - a.distance) / (b.distance - a.distance), towards: b))
                next += step
            }
        }
        // The last piece is shorter, unless there is nothing left.
        if last.distance - places[places.count - 1].distance > 1 || places.count == 1 { places.append(last) }
        return places.map { Point(latitude: $0.latitude, longitude: $0.longitude, distance: $0.distance, time: $0.time) }
    }
}

extension RunTrace.Point {
    func meters(to other: Self) -> Double {
        let north = (other.latitude - latitude) * RouteTrack.Place.metersPerDegree
        let across = RouteTrack.Place.across(from: longitude, to: other.longitude)
        let east = across * cos((latitude + other.latitude) / 2 * .pi / 180) * RouteTrack.Place.metersPerDegree
        return hypot(east, north)
    }

    /// Whether nobody knows the way to the next point. A pause in one place
    /// leaves nothing out.
    func isUnknown(to next: Self) -> Bool { next.isAfterGap && meters(to: next) > 30 }
}

extension RunTrace {
    /// Meters along the points, with what the device measured before the first,
    /// after the last and while there was a pause or a gap. Averaged GPS measures the same way about the same
    /// each time, which two devices don't.
    var length: Double {
        guard let first = points.first, let last = points.last else { return 0 }
        return first.distance + total - last.distance + zip(points, points.dropFirst()).reduce(0) { sum, step in
            sum + (step.1.isAfterGap ? step.1.distance - step.0.distance : step.0.meters(to: step.1))
        }
    }

    /// Whether GPS saw nearly all of the way. Nobody can say where the rest went.
    var isComplete: Bool {
        guard let first = points.first, let last = points.last else { return false }
        let missing = zip(points, points.dropFirst()).filter { $0.isUnknown(to: $1) }
            .reduce(0) { $0 + max($1.0.meters(to: $1.1), $1.1.distance - $1.0.distance) }
        return first.distance <= 150 && total - last.distance <= 150 && missing <= max(100, 0.05 * total)
    }

    /// The points between two distances, with one exactly at each end.
    func part(from start: Double, to end: Double) -> [Point] {
        var part: [Point] = []
        for (a, b) in zip(points, points.dropFirst()) where b.distance > start && a.distance < end && b.distance > a.distance {
            func between(_ meters: Double) -> Point { a.moved((meters - a.distance) / (b.distance - a.distance), towards: b) }
            if part.isEmpty { part.append(a.distance < start ? between(start) : a) }
            part.append(b.distance > end ? between(end) : b)
        }
        return part
    }
}

extension RunTrace {
    /// The same, but only up to the closest pause or gap on each side of a place.
    func unbroken(from start: Double, to end: Double, around middle: Double) -> [Point] {
        let part = part(from: start, to: end)
        let first = part.lastIndex { $0.isAfterGap && $0.distance <= middle } ?? 0
        let last = part.firstIndex { $0.isAfterGap && $0.distance > middle } ?? part.count
        return Array(part[first..<last])
    }
}

extension RunTrace.Point {
    func moved(_ share: Double, towards other: Self) -> Self {
        var moved = other
        moved.latitude = latitude + (other.latitude - latitude) * share
        moved.longitude = longitude + RouteTrack.Place.across(from: longitude, to: other.longitude) * share
        moved.distance = distance + (other.distance - distance) * share
        moved.time = time + (other.time - time) * share
        return moved
    }
}

/// Saved as packed numbers, because a thousand runs have half a million points.
extension RunTrace: Codable {
    private enum Key: CodingKey { case points, total, climbs }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        points = Self.unpacked(try values.decode(Data.self, forKey: .points))
        total = try values.decode(Double.self, forKey: .total)
        climbs = try values.decode([Climb].self, forKey: .climbs)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(Self.packed(points), forKey: .points)
        try values.encode(total, forKey: .total)
        try values.encode(climbs, forKey: .climbs)
    }

    private static let numbers = 6

    /// About a centimeter for the place, and tenths of the rest.
    static func packed(_ points: [Point]) -> Data {
        var data = Data(capacity: 4 * numbers * points.count)
        for point in points {
            let values = [
                point.latitude * 1e7, point.longitude * 1e7, point.distance * 10, point.time * 10,
                (point.heartRate ?? 0) * 10, point.isAfterGap ? 1 : 0,
            ].compactMap { Int32(exactly: $0.rounded()) }
            // Leaves out a place that isn't on Earth instead of crashing on it.
            guard values.count == numbers else { continue }
            for value in values { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        }
        return data
    }

    static func unpacked(_ data: Data) -> [Point] {
        data.withUnsafeBytes { bytes in
            stride(from: 0, through: bytes.count - 4 * numbers, by: 4 * numbers).map { start in
                func value(_ index: Int) -> Double {
                    Double(Int32(littleEndian: bytes.loadUnaligned(fromByteOffset: start + 4 * index, as: Int32.self)))
                }
                return Point(
                    latitude: value(0) / 1e7, longitude: value(1) / 1e7, distance: value(2) / 10, time: value(3) / 10,
                    heartRate: value(4) > 0 ? value(4) / 10 : nil, isAfterGap: value(5) == 1
                )
            }
        }
    }
}
