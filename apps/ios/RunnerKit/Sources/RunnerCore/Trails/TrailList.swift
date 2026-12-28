import Foundation

/// The trails of one region, kept on the phone so that searching them tells
/// nobody anything and works without a signal.
public struct TrailList: Sendable {
    /// A trail with how far away it is.
    public struct Found: Equatable, Identifiable, Sendable {
        public let trail: Trail
        /// Meters to the closest part of it. Nil when searching without a place.
        public let away: Double?
        public var id: String { trail.id }
    }

    private struct File: Decodable {
        let version: Int
        let region: String
        let name: String
        let trails: [Trail]
    }

    struct Known: Sendable {
        let trail: Trail
        let words: String
        let line: [RouteTrack.Place]
        let box: Box
    }

    /// The degrees that a line stays within, and about 100 m more, to skip the
    /// trails that are far away.
    struct Box: Sendable {
        let latitudes: ClosedRange<Double>
        let longitudes: ClosedRange<Double>

        init?(_ line: some Sequence<RouteTrack.Place>) {
            let latitudes = line.map(\.latitude), longitudes = line.map(\.longitude)
            guard let south = latitudes.min(), let north = latitudes.max(), let west = longitudes.min(), let east = longitudes.max()
            else { return nil }
            let more = 0.001
            (self.latitudes, self.longitudes) = (south - more...north + more, west - more...east + more)
        }

        func overlaps(_ other: Box) -> Bool { latitudes.overlaps(other.latitudes) && longitudes.overlaps(other.longitudes) }
    }

    public static let currentVersion = 1
    /// Such as "us/new-hampshire".
    public let region: String
    /// Such as "New Hampshire".
    public let name: String
    let known: [Known]

    public var trails: [Trail] { known.map(\.trail) }
    public var count: Int { known.count }

    public func trail(_ id: String) -> Trail? { known.first { $0.trail.id == id }?.trail }

    /// The file as downloaded, packed or not.
    public init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: Gzip.isPacked(data) ? Gzip.unpacked(data, limit: 100 << 20) : data)
        guard file.version == Self.currentVersion else { throw CocoaError(.fileReadUnknown) }
        var places = 0
        let trails = try file.trails.filter { trail in
            guard trail.isSound else { return false }
            places += trail.places.count
            // They all stay in memory. New Hampshire has about 130,000.
            guard places <= 3_000_000 else { throw CocoaError(.fileReadCorruptFile) }
            return true
        }
        guard !trails.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        self.init(region: file.region, name: file.name, trails: trails)
    }

    public init(region: String, name: String, trails: [Trail]) {
        self.init(region: region, name: name, known: trails.compactMap(Self.known))
    }

    private init(region: String, name: String, known: [Known]) {
        (self.region, self.name, self.known) = (region, name, known)
    }

    /// Nil without a line, which has no place on the map.
    private static func known(_ trail: Trail) -> Known? {
        let line = trail.places
        return Box(line).map { Known(trail: trail, words: plain("\(trail.name) \(trail.area ?? "")"), line: line, box: $0) }
    }

    /// With trails that aren't in it yet, such as one saved from a region that
    /// was removed.
    public func adding(_ trails: [Trail]) -> TrailList {
        var ids = Set(known.map(\.trail.id))
        let new = trails.filter { ids.insert($0.id).inserted }
        return new.isEmpty ? self : TrailList(region: region, name: name, known: known + new.compactMap(Self.known))
    }

    /// The best matches first: the closest ones, or without a place those whose
    /// name starts with the text.
    public func search(
        _ filter: TrailFilter = TrailFilter(), near place: (latitude: Double, longitude: Double)? = nil, limit: Int = 200
    ) -> [Found] {
        let words = Self.plain(filter.text).split(separator: " ")
        let matches = known.filter { one in
            filter.allows(one.trail) && words.allSatisfy { one.words.hasPrefix($0) || one.words.contains(" \($0)") }
        }
        let start = words.joined(separator: " ")
        // Naming a trail means that one, however far away it is.
        func rank(_ one: Known) -> Int {
            guard !start.isEmpty else { return 0 }
            let name = Self.plain(one.trail.name)
            return name == start ? 0 : name.hasPrefix(start) ? 1 : words.allSatisfy { name.contains($0) } ? 2 : 3
        }
        guard let place else {
            return matches.map { (rank($0), $0) }
                .sorted { ($0.0, $0.1.words, $0.1.trail.id) < ($1.0, $1.1.words, $1.1.trail.id) }
                .prefix(limit).map { Found(trail: $0.1.trail, away: nil) }
        }
        return matches.map { (rank: rank($0), away: Self.meters(from: place, to: $0.line), trail: $0.trail) }
            .sorted { ($0.rank, $0.away, $0.trail.id) < ($1.rank, $1.away, $1.trail.id) }
            .prefix(limit).map { Found(trail: $0.trail, away: $0.away) }
    }

    /// The trail closest to a tap on the map, among those shown there.
    public static func nearest(
        latitude: Double, longitude: Double, within reach: Double, among found: [Found]
    ) -> Found? {
        found.map { ($0, meters(from: (latitude, longitude), to: $0.trail.places)) }
            .filter { $0.1 <= reach }.min { $0.1 < $1.1 }?.0
    }

    static func meters(from place: (latitude: Double, longitude: Double), to line: [RouteTrack.Place]) -> Double {
        guard let first = line.first else { return .infinity }
        let start = RouteTrack.Place(latitude: place.latitude, longitude: place.longitude, distance: 0, time: 0)
        var best = first.meters(toLatitude: place.latitude, longitude: place.longitude)
        for (a, b) in zip(line, line.dropFirst()) {
            // Too far away to matter, which saves most of the work.
            if a.meters(toLatitude: place.latitude, longitude: place.longitude) - (b.distance - a.distance) > best { continue }
            let near = a.moved(a.share(towards: b, nearestTo: (place.latitude, place.longitude)), towards: b)
            best = min(best, start.meters(toLatitude: near.latitude, longitude: near.longitude))
        }
        return best
    }

    /// Without accents, capitals and signs, so "Mt. Washington" finds "Mount Washington".
    static func plain(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        return folded.split { !$0.isLetter && !$0.isNumber }.map { $0 == "mt" ? "mount" : $0 }
            .joined(separator: " ")
    }
}

public struct TrailFilter: Equatable, Sendable {
    public enum Length: Int, CaseIterable, Sendable {
        case short, medium, long

        /// Meters one way.
        public func range(in units: RunFormat.Units) -> Range<Double> {
            TrailFilter.range(rawValue, units == .miles ? [3 * units.length, 8 * units.length] : [5000, 12_000])
        }
    }

    public enum Climb: Int, CaseIterable, Sendable {
        case little, some, much

        /// Meters up.
        public func range(in units: RunFormat.Units) -> Range<Double> {
            TrailFilter.range(rawValue, units == .miles ? [500 * 0.3048, 1500 * 0.3048] : [150, 500])
        }
    }

    private static func range(_ index: Int, _ steps: [Double]) -> Range<Double> {
        (index == 0 ? 0 : steps[index - 1])..<(index == steps.count ? .infinity : steps[index])
    }

    /// Steps are in round numbers of these.
    public let units: RunFormat.Units
    public var text = ""
    /// Empty means any, here and below.
    public var levels: Set<Trail.Level> = []
    public var lengths: Set<Length> = []
    public var climbs: Set<Climb> = []

    public init(units: RunFormat.Units = .kilometers) { self.units = units }

    /// Anything besides the text.
    public var isOn: Bool { !levels.isEmpty || !lengths.isEmpty || !climbs.isEmpty }

    /// A trail whose climb isn't known only shows up when nobody asked for one.
    func allows(_ trail: Trail) -> Bool {
        (levels.isEmpty || trail.level.map(levels.contains) ?? false)
            && (lengths.isEmpty || lengths.contains { $0.range(in: units).contains(trail.distance) })
            && (climbs.isEmpty || trail.climb.map { climb in climbs.contains { $0.range(in: units).contains(climb) } } ?? false)
    }
}
