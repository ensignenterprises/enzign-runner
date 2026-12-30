import Foundation

/// What to show of a run or hike besides its time. The owner chooses.
public struct ShareChoice: Codable, Equatable, Sendable {
    /// The route of a run, or the trail of a hike.
    public private(set) var map: Bool
    /// Where they were at each moment.
    public private(set) var flyover: Bool
    public var heartRate: Bool

    public init(map: Bool = false, flyover: Bool = false, heartRate: Bool = false) {
        (self.map, self.flyover, self.heartRate) = (map || flyover, flyover, heartRate)
    }

    /// A trail is public, and a run often begins at someone's door.
    public static func usual(_ activity: Activity) -> ShareChoice {
        activity == .hike ? ShareChoice(map: true, flyover: true) : ShareChoice()
    }

    public mutating func setMap(_ isOn: Bool) { (map, flyover) = (isOn, isOn && flyover) }

    /// A flyover needs the map.
    public mutating func setFlyover(_ isOn: Bool) { (map, flyover) = (map || isOn, isOn) }
}

/// A run or hike that its owner sent to someone.
///
/// With a map, every number is only about the part that the map shows. The
/// length of the rest would tell how far it is from the end of the line to
/// someone's door, no matter how much of the line is hidden.
public struct SharedOuting: Codable, Equatable, Identifiable, Sendable {
    public struct Person: Codable, Hashable, Identifiable, Sendable {
        /// Made up by the phone. It says who two outings are from.
        public let id: UUID
        public var name: String

        public init(id: UUID, name: String) { (self.id, self.name) = (id, name) }
    }

    /// The fastest over a distance that records are kept for.
    public struct Best: Codable, Hashable, Sendable {
        public var meters: Double
        public var seconds: Double
        /// Other times depend on GPS, and are shown as estimates.
        public var isRace: Bool
    }

    /// One line on the map without a gap.
    public struct Line: Codable, Equatable, Sendable {
        fileprivate var line: String
        /// Whole seconds at each place, from the start of what shows. Nil
        /// without a flyover.
        fileprivate var times: String?
        /// Whole meters above the sea at each place.
        fileprivate var heights: String?
    }

    /// Where on a trail someone was. Both have as many numbers.
    public struct Walk: Codable, Equatable, Sendable {
        fileprivate var meters: String
        fileprivate var times: String
    }

    /// Which one it is on this phone. An id alone isn't enough, because its
    /// sender chose it: two people could send the same one.
    public struct Key: Codable, Hashable, Sendable {
        public let person: UUID
        public let outing: UUID

        public init(person: UUID, outing: UUID) { (self.person, self.outing) = (person, outing) }
    }

    /// Goes up when an older app would read a file wrong.
    static let currentVersion = 1

    let version: Int
    /// The same each time an outing is sent, so a new copy takes the place of
    /// the old one.
    public let id: UUID
    public internal(set) var by: Person
    public var key: Key { Key(person: by.id, outing: id) }
    public let activity: Activity
    /// Such as "2026-10-04", where it was. Never the time of day.
    public let day: String
    /// Nil when it isn't known, such as without GPS.
    public let meters: Double?
    /// Pauses left out.
    public let seconds: Double
    /// Without a hike's rests.
    public let movingSeconds: Double
    public let climb: Double?
    public internal(set) var heartRate: Double?
    public internal(set) var bests: [Best]
    /// The trail of a hike, from the map and not from the recording.
    public internal(set) var trail: Trail?
    /// About how many seconds the whole trail took. Nil when only a part of it
    /// was hiked.
    public internal(set) var trailTime: Double?
    /// The route of a run.
    var lines: [Line]?
    var walks: [Walk]?

    private enum CodingKeys: String, CodingKey {
        case version, id, by, activity, day, meters, seconds, movingSeconds = "moving", climb, heartRate = "heart", bests, trail, trailTime, lines, walks
    }
}

// MARK: - Making one

extension SharedOuting {
    /// Nil when nothing can be said about it, such as without any time.
    ///
    /// A map is left out when there is none to show: without a route, without
    /// the phone's privacy key, or for a hike that wasn't on a known trail.
    /// `trail` must be one that everyone may see, and never a friend's file.
    public static func make(
        _ recording: RunRecording, _ run: RunAnalysis, choice: ShareChoice, by person: Person, id: UUID,
        trail: Trail? = nil, races: Set<Double> = [], wrong: Set<Double> = [], key: PrivacyKey?, calendar: Calendar = .current
    ) -> SharedOuting? {
        guard run.total.time >= 1 else { return nil }
        let shown = choice.map && run.tracks.canPlaceDistance ? key.flatMap { key in
            run.activity == .hike ? trail.flatMap { Shown(recording, run, along: $0, key: key) } : Shown(recording, run, key: key)
        } : nil
        let parts = shown?.parts ?? [run.total]
        let seconds = parts.reduce(0) { $0 + $1.time }
        guard seconds >= 1 else { return nil }
        let meters = shown == nil ? run.knownDistance : parts.reduce(0) { $0 + $1.distance }
        let climbs = shown?.climbs ?? [run.total.gain], beats = parts.filter { $0.averageHeartRate != nil && $0.time > 0 }
        let beating = beats.reduce(0) { $0 + $1.time }
        return SharedOuting(
            version: currentVersion, id: id, by: person, activity: run.activity,
            day: Self.day(of: recording.startedAt, calendar: calendar),
            meters: meters.map { $0.rounded() }, seconds: seconds.rounded(),
            movingSeconds: parts.reduce(0) { $0 + $1.movingTime }.rounded(),
            climb: climbs.contains(nil) ? nil : climbs.reduce(0) { $0 + ($1 ?? 0) }.rounded(),
            heartRate: choice.heartRate && beating > 0 ? (beats.reduce(0) { $0 + ($1.averageHeartRate ?? 0) * $1.time } / beating).rounded() : nil,
            // A longer one would tell that there was more than what shows.
            bests: run.bestEfforts().filter { $0.distance <= meters ?? 0 && !wrong.contains($0.distance) }
                .map { Best(meters: $0.distance, seconds: ($0.time * 10).rounded() / 10, isRace: races.contains($0.distance)) },
            trail: shown?.walk == nil ? nil : trail, trailTime: shown?.trailTime?.rounded(),
            lines: shown.flatMap { $0.walk == nil ? $0.lines(run, withTimes: choice.flyover) : nil },
            walks: choice.flyover ? shown?.walk.map { $0.shared } : nil
        )
    }

    /// Such as "2026-10-04", where the phone is.
    public static func day(of date: Date, calendar: Calendar = .current) -> String {
        // Phones can count years in other ways.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let day = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// The day somewhere else, such as where the phone was a moment ago.
    public static func day(of date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return day(of: date, calendar: calendar)
    }

    public var hasMap: Bool { trail != nil || lines != nil }
    public var hasFlyover: Bool { walks?.isEmpty == false || lines?.contains { $0.times != nil } == true }

    /// The same with less in it, for someone else. Its numbers never change.
    public func showing(_ choice: ShareChoice, by person: Person? = nil, wrong: Set<Double> = []) -> SharedOuting {
        var less = self
        if let person { less.by = person }
        if !choice.heartRate { less.heartRate = nil }
        less.bests.removeAll { wrong.contains($0.meters) }
        if !choice.map { (less.trail, less.trailTime, less.lines) = (nil, nil, nil) }
        if !choice.flyover {
            less.walks = nil
            less.lines = less.lines?.map { Line(line: $0.line, times: nil, heights: $0.heights) }
        }
        return less
    }

    /// The part of an outing that others may see.
    private struct Shown {
        var parts: [Stretch] = []
        /// Only from the ground that shows. Smoothing would mix in what is next to it.
        private(set) var climbs: [Double?] = []
        private var elevations: [Elevation?] = []
        private var places: [[RouteTrack.Place]] = []
        private(set) var walk: TrailWalk?
        private(set) var trailTime: Double?

        /// A run, without the area around its start and finish.
        init?(_ recording: RunRecording, _ run: RunAnalysis, key: PrivacyKey) {
            guard let track = RouteTrack(recording, run, hidingEndsWith: key) else { return nil }
            places = Array(track.lines.filter { ($0.last?.distance ?? 0) > ($0.first?.distance ?? 0) }.prefix(SharedOuting.mostLines))
            measure(places.map { .init(start: ($0[0].distance, $0[0].time), end: ($0[$0.count - 1].distance, $0[$0.count - 1].time)) }, recording, run)
            guard !parts.isEmpty else { return nil }
        }

        /// A hike, as far as it was on the trail.
        init?(_ recording: RunRecording, _ run: RunAnalysis, along trail: Trail, key: PrivacyKey) {
            let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
            let hidden = HiddenPlaces(recording, route: recording.cleanRoute(clock), clock: clock, key: key)
            // Without a start, nobody can say whether that was the end of the trail.
            guard !hidden.isUnknown, let track = RouteTrack(recording, run), let whole = TrailWalk(track.lines, along: trail),
                  let walk = whole.hiding({
                      hidden.contains(RoutePoint(time: 0, latitude: $0.latitude, longitude: $0.longitude, altitude: 0, accuracy: 0, altitudeAccuracy: 0))
                  }), walk.parts.count <= SharedOuting.mostLines else { return nil }
            // Only from what shows, or it would tell more than that.
            (self.walk, trailTime) = (walk, walk.bestTime(climb: trail.climb, descent: trail.descent))
            measure(walk.parts.map { .init(start: ($0[0].distance, $0[0].time), end: ($0[$0.count - 1].distance, $0[$0.count - 1].time)) }, recording, run)
        }

        private mutating func measure(_ shown: [Tracks.Part], _ recording: RunRecording, _ run: RunAnalysis) {
            let measured = run.tracks.measure(recording, shown)
            (parts, elevations) = (measured.map(\.stretch), measured.map(\.elevation))
            // Too short to say anything about.
            climbs = zip(shown, elevations).map { part, heights in heights?.climb(from: 0, to: part.length).gain ?? (part.length < 2 * Elevation.step ? 0 : nil) }
        }

        /// Fewer places, but at least one every 50 m, so a flyover keeps its pace.
        func lines(_ run: RunAnalysis, withTimes: Bool) -> [Line] {
            var before = 0.0
            return zip(places, elevations).map { line, heights in
                let pieces = RouteTrack.pieces(line, every: 50).map { RouteTrack.simplified($0) }
                let kept = pieces.enumerated().flatMap { $0.offset == 0 ? $0.element[...] : $0.element.dropFirst() }
                let start = line[0].time
                defer { before += line[line.count - 1].time - start }
                return Line(
                    line: Polyline.packed(kept),
                    times: withTimes ? Polyline.packed(kept.map { Int((before + $0.time - start).rounded()) }) : nil,
                    heights: heights.map { heights in Polyline.packed(kept.map { Int(heights.altitude(at: $0.distance - line[0].distance).rounded()) }) }
                )
            }
        }
    }
}

extension TrailWalk {
    fileprivate var shared: [SharedOuting.Walk] {
        moments(atMost: 200).map { moments in
            SharedOuting.Walk(
                meters: Polyline.packed(moments.map { Int($0.meters.rounded()) }), times: Polyline.packed(moments.map { Int($0.time.rounded()) })
            )
        }
    }
}

// MARK: - Files

extension SharedOuting {
    public enum Problem: Error {
        case notAnOuting
        /// Made by a newer app.
        case newer
    }

    /// Lines or walks. More make a file that nobody opens.
    static let mostLines = 500

    /// Larger files are something else.
    public static let largest = 1 << 20
    public static let longestName = 40
    public static let fileExtension = "enzignrun"

    /// Shows who a file is from. Only the phone with the private key can make
    /// one, and a person's id comes from their public key. So nobody can send
    /// something as another person.
    public struct Seal: Equatable, Sendable {
        /// The public key: P-256, uncompressed as in X9.63.
        public var key: Data
        /// ECDSA with SHA-256 over the text of the outing, in DER.
        public var signature: Data

        public init(key: Data, signature: Data) { (self.key, self.signature) = (key, signature) }
    }

    private struct Envelope: Codable {
        var version: Int
        /// The outing as text, because the seal is about its exact bytes.
        var outing: String
        var key: Data
        var signature: Data
    }

    /// `seal` signs with this phone's key.
    public func file(_ seal: (Data) throws -> Seal) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let text = try encoder.encode(self), sealed = try seal(text)
        return try encoder.encode(Envelope(
            version: Self.currentVersion, outing: String(decoding: text, as: UTF8.self), key: sealed.key, signature: sealed.signature
        ))
    }

    /// Checks everything, because it can come from anyone. `owner` gives the id
    /// that belongs to a seal, or nil when the seal is wrong.
    public static func read(_ data: Data, owner: (Data, Seal) -> UUID?) throws -> SharedOuting {
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        guard data.count <= largest, let header = try? decoder.decode(Header.self, from: data), header.version >= 1 else { throw Problem.notAnOuting }
        guard header.version <= currentVersion else { throw Problem.newer }
        guard let file = try? decoder.decode(Envelope.self, from: data) else { throw Problem.notAnOuting }
        let text = Data(file.outing.utf8)
        guard let person = owner(text, Seal(key: file.key, signature: file.signature)),
              var outing = try? decoder.decode(SharedOuting.self, from: text), outing.by.id == person, outing.isSound,
              let name = HikeFile.cleaned(outing.by.name.replacingOccurrences(of: "\n", with: " "), longest: longestName) else { throw Problem.notAnOuting }
        outing.by.name = name
        return outing
    }

    private var isSound: Bool {
        let longest = 1_000_000.0, tenDays = 864_000.0
        guard version == Self.currentVersion, (1...tenDays).contains(seconds), (0...tenDays).contains(movingSeconds), movingSeconds <= seconds + 1,
              meters.map({ (0...longest).contains($0) }) ?? true, climb.map({ (0...100_000).contains($0) }) ?? true,
              heartRate.map({ (20...260).contains($0) }) ?? true, trailTime.map({ (1...tenDays).contains($0) }) ?? true,
              date != nil, bests.count <= BestEffort.distances.count, Set(bests.map(\.meters)).count == bests.count else { return false }
        // Nobody sprints faster than this, over any distance.
        guard bests.allSatisfy({ BestEffort.distances.contains($0.meters) && ($0.meters / 12.5...tenDays).contains($0.seconds) }) else { return false }
        if let trail {
            guard activity == .hike, trail.isSound, HikeFile.cleaned(trail.name, longest: 200) == trail.name else { return false }
        } else if trailTime != nil || walks != nil {
            return false
        }
        // A hike never comes with a recording, whatever a file says.
        guard activity == .run || lines == nil, (lines ?? []).count <= Self.mostLines, (walks ?? []).count <= Self.mostLines else { return false }
        return route.count == (lines ?? []).count && steps.count == (walks ?? []).count
    }

    /// Noon of the day, in this phone's time zone. Nil when there is no such day.
    public var date: Date? { Self.date(day) }

    public static func date(of day: String) -> Date? { date(day) }

    static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        let numbers = day.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard day.utf8.count == 10, numbers.count == 3, let year = numbers[0], let month = numbers[1], let number = numbers[2],
              (1900...2200).contains(year) else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = DateComponents(year: year, month: month, day: number, hour: 12)
        guard let date = gregorian.date(from: parts), gregorian.dateComponents([.year, .month, .day], from: date) == DateComponents(year: year, month: month, day: number) else { return nil }
        return date
    }
}

// MARK: - Showing one

extension SharedOuting {
    /// One place of a flyover, or of a route without one.
    public struct Moment: Equatable, Sendable {
        public var place: RouteTrack.Place
        /// Nil without a flyover.
        public var time: Double?
        public var height: Double?
    }

    /// The lines of a run, or none. Damaged ones are left out.
    public var route: [[Moment]] {
        (lines ?? []).compactMap { line in
            let places = Polyline.places(line.line)
            guard (2...20_000).contains(places.count) else { return nil }
            let times = line.times.map { Polyline.numbers($0) }, heights = line.heights.map { Polyline.numbers($0) }
            if let times { guard times.count == places.count, Self.isClock(times) else { return nil } }
            if let heights { guard heights.count == places.count, heights.allSatisfy({ (-1000...10_000).contains($0) }) else { return nil } }
            return places.indices.map { index in
                Moment(place: places[index], time: times.map { Double($0[index]) }, height: heights.map { Double($0[index]) })
            }
        }
    }

    /// Its shape for a list, without a map. Nil when only the time was sent.
    public var outline: RouteShape? { trail?.outline ?? RouteShape.whole(route.map { $0.map(\.place) }) }

    /// Such as "6.13 mi", or how long it took without a distance.
    public func title(_ format: RunFormat) -> String { trail?.name ?? meters.map(format.distance) ?? format.duration(seconds) }

    /// Meters along the trail at each time, in the parts that show.
    public var steps: [[(meters: Double, time: Double)]] {
        guard let trail else { return [] }
        return (walks ?? []).compactMap { walk in
            let meters = Polyline.numbers(walk.meters), times = Polyline.numbers(walk.times)
            guard (2...20_000).contains(meters.count), meters.count == times.count, Self.isClock(times),
                  meters.allSatisfy({ $0 >= 0 && Double($0) <= trail.distance * 1.5 + 100 }) else { return nil }
            return zip(meters, times).map { (Double($0), Double($1)) }
        }
    }

    private static func isClock(_ times: [Int]) -> Bool {
        (times.first ?? -1) >= 0 && (times.last ?? 0) <= 864_000 && zip(times, times.dropFirst()).allSatisfy { $0 <= $1 }
    }
}
