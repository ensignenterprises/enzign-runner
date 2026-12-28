import Foundation

/// The weather to come at a trail, from the US National Weather Service. It is
/// a forecast for the few kilometers around the trail's highest point.
public struct TrailForecast: Codable, Equatable, Sendable {
    public struct Hour: Codable, Equatable, Sendable {
        public let start: Date
        public let end: Date
        public let isDay: Bool
        /// Celsius.
        public let temperature: Double
        /// Nil when the words say nothing we have an icon for.
        public let condition: Weather.Condition?
        /// Of rain or snow, from 0 to 1.
        public let chance: Double?
        /// Meters per second, the most when it is a range.
        public let wind: Double?

        public init(
            start: Date, end: Date, isDay: Bool, temperature: Double, condition: Weather.Condition?, chance: Double?, wind: Double?
        ) {
            (self.start, self.end, self.isDay, self.temperature) = (start, end, isDay, temperature)
            (self.condition, self.chance, self.wind) = (condition, chance, wind)
        }
    }

    /// What is left of a day, in the trail's time zone.
    public struct Day: Equatable, Identifiable, Sendable {
        public let start: Date
        public let hours: [Hour]
        public let low: Double
        public let high: Double
        public let condition: Weather.Condition?
        public let chance: Double?
        public let wind: Double?
        public var id: Date { start }
    }

    /// Such as "Winter Storm Warning".
    public struct Alert: Codable, Equatable, Sendable {
        public let event: String
        public let start: Date?
        public let end: Date?

        public init(event: String, start: Date?, end: Date?) { (self.event, self.start, self.end) = (event, start, end) }
    }

    public let hours: [Hour]
    /// Meters above the sea of the ground the forecast is for.
    public let elevation: Double?
    public let timeZone: TimeZone
    public let readAt: Date
    /// Nil when they could not be read, which doesn't mean there are none.
    public let alerts: [Alert]?

    public init(hours: [Hour], elevation: Double?, timeZone: TimeZone, readAt: Date, alerts: [Alert]?) {
        (self.hours, self.elevation, self.timeZone) = (hours, elevation, timeZone)
        (self.readAt, self.alerts) = (readAt, alerts)
    }

    /// Days with at least one hour to come.
    public func days(from now: Date) -> [Day] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let left = Dictionary(grouping: hours.filter { $0.end > now }) { calendar.startOfDay(for: $0.start) }
        return left.sorted { $0.key < $1.key }.compactMap { start, hours in
            let temperatures = hours.map(\.temperature)
            guard let low = temperatures.min(), let high = temperatures.max() else { return nil }
            // People hike by day. In the evening only the night is left.
            let day = hours.filter(\.isDay)
            return Day(
                start: start, hours: hours, low: low, high: high, condition: Self.worst(day.isEmpty ? hours : day),
                chance: hours.compactMap(\.chance).max(), wind: hours.compactMap(\.wind).max()
            )
        }
    }

    /// One icon for many hours: a storm always, rain and snow when they are
    /// likely enough to plan for, and otherwise what most hours have.
    private static func worst(_ hours: [Hour]) -> Weather.Condition? {
        if hours.contains(where: { $0.condition == .storm }) { return .storm }
        let wet = hours.filter { ($0.condition == .snow || $0.condition == .rain) && $0.chance ?? 1 >= 0.3 }
        if !wet.isEmpty { return wet.contains { $0.condition == .snow } ? .snow : .rain }
        let counts = Dictionary(grouping: hours.compactMap(\.condition)) { $0 }.mapValues(\.count)
        return counts.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key
    }

    /// Alerts that aren't over, each kind once.
    public func alerts(at now: Date) -> [Alert]? {
        var seen: Set<String> = []
        return alerts?.filter { $0.end ?? .distantFuture > now && seen.insert($0.event).inserted }
    }

    /// Whether it is time to ask again.
    public func isOld(at now: Date) -> Bool { !(0..<1800).contains(now.timeIntervalSince(readAt)) }
}

extension Trail {
    /// Where to ask for the weather: its highest point, where the weather is
    /// worst, to about a kilometer. It is never the place of the phone.
    public var forecastPlace: (latitude: Double, longitude: Double)? {
        let line = places
        guard let last = line.last else { return nil }
        var place = line[line.count / 2]
        if heights.count > 1, let top = heights.indices.max(by: { heights[$0] < heights[$1] }) {
            // The heights are evenly spaced along the line. Its points are not:
            // a straight part has only its ends.
            let along = last.distance * Double(top) / Double(heights.count - 1)
            if let (a, b) = zip(line, line.dropFirst()).first(where: { $1.distance >= along }), b.distance > a.distance {
                place = a.moved((along - a.distance) / (b.distance - a.distance), towards: b)
            }
        }
        return ((place.latitude * 100).rounded() / 100, (place.longitude * 100).rounded() / 100)
    }
}

/// Reads the answers of api.weather.gov.
public enum WeatherService {
    /// Which square of the forecast a place is in.
    public struct Spot: Equatable, Sendable {
        /// Such as "TFX/97,60".
        public let grid: String
        public let timeZone: TimeZone
    }

    /// Paths on the server.
    public static func spotPath(latitude: Double, longitude: Double) -> String { "points/\(number(latitude)),\(number(longitude))" }
    public static func hoursPath(_ spot: Spot) -> String { "gridpoints/\(spot.grid)/forecast/hourly" }
    public static func alertsQuery(latitude: Double, longitude: Double) -> String { "\(number(latitude)),\(number(longitude))" }

    private static func number(_ degrees: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), degrees)
    }

    public static func spot(_ data: Data) throws -> Spot {
        struct Answer: Decodable {
            struct Properties: Decodable { let gridId: String, gridX: Int, gridY: Int, timeZone: String }
            let properties: Properties
        }
        let found = try JSONDecoder().decode(Answer.self, from: data).properties
        // It becomes part of an address.
        guard (1...8).contains(found.gridId.utf8.count), found.gridId.utf8.allSatisfy({ (65...90).contains($0) }),
              let zone = TimeZone(identifier: found.timeZone) else { throw CocoaError(.fileReadCorruptFile) }
        return Spot(grid: "\(found.gridId)/\(found.gridX),\(found.gridY)", timeZone: zone)
    }

    /// The hours, and the height of the ground they are for.
    public static func hours(_ data: Data) throws -> (hours: [TrailForecast.Hour], elevation: Double?) {
        struct Amount: Decodable { let value: Double? }
        struct Period: Decodable {
            let startTime: Date, endTime: Date, isDaytime: Bool, temperature: Double, temperatureUnit: String
            let probabilityOfPrecipitation: Amount?, windSpeed: String?, shortForecast: String?
        }
        struct Answer: Decodable {
            struct Properties: Decodable { let periods: [Period], elevation: Amount? }
            let properties: Properties
        }
        let found = try decoder.decode(Answer.self, from: data).properties
        let hours = found.periods.prefix(400).map { period in
            TrailForecast.Hour(
                start: period.startTime, end: period.endTime, isDay: period.isDaytime,
                temperature: period.temperatureUnit == "F" ? (period.temperature - 32) * 5 / 9 : period.temperature,
                condition: period.shortForecast.flatMap(condition),
                chance: period.probabilityOfPrecipitation?.value.map { min(max($0 / 100, 0), 1) }, wind: period.windSpeed.flatMap(speed)
            )
        }
        guard !hours.isEmpty, hours.allSatisfy({ (-100...70).contains($0.temperature) }) else { throw CocoaError(.fileReadCorruptFile) }
        return (hours, found.elevation?.value)
    }

    public static func alerts(_ data: Data) throws -> [TrailForecast.Alert] {
        struct Answer: Decodable {
            struct Feature: Decodable { let properties: Properties }
            struct Properties: Decodable { let event: String, onset: Date?, ends: Date?, expires: Date? }
            let features: [Feature]
        }
        return try decoder.decode(Answer.self, from: data).features.map {
            // `expires` is only when the message is replaced.
            TrailForecast.Alert(event: $0.properties.event, start: $0.properties.onset, end: $0.properties.ends ?? $0.properties.expires)
        }
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The worst that the words name, such as "Chance Rain And Snow Showers".
    static func condition(_ words: String) -> Weather.Condition? {
        let words = words.lowercased()
        let known: [(Weather.Condition, [String])] = [
            (.storm, ["thunder", "tornado", "hurricane", "tropical storm"]),
            (.snow, ["snow", "blizzard", "flurries", "sleet", "wintry", "ice"]),
            (.rain, ["rain", "showers", "drizzle"]),
            (.fog, ["fog", "smoke", "haze"]),
            (.cloudy, ["mostly cloudy", "partly", "cloudy", "overcast"]),
            (.wind, ["wind", "breezy", "blustery"]),
            (.clear, ["sunny", "clear", "fair"]),
        ]
        return known.first { _, names in names.contains { words.contains($0) } }?.0
    }

    /// Meters per second from "24 km/h", "10 to 15 mph" or the like.
    static func speed(_ text: String) -> Double? {
        let numbers = text.split { !$0.isNumber && $0 != "." }.compactMap { Double($0) }
        guard let most = numbers.max(), most < 500 else { return nil }
        if text.contains("km/h") { return most / 3.6 }
        return text.contains("mph") ? most * 0.44704 : nil
    }
}

/// The last forecasts read, for a trailhead without a signal.
public struct ForecastFile: Sendable {
    /// Enough for a trip, and small to read.
    static let most = 20
    private let file: SavedFile<[String: TrailForecast]>

    public init(url: URL) { file = SavedFile(url: url) }

    /// By trail. They can be read again, so a broken file is no loss.
    public func load(at now: Date) -> [String: TrailForecast] {
        guard case .value(let all)? = try? file.read() else { return [:] }
        return Self.kept(all, at: now)
    }

    public func save(_ forecasts: [String: TrailForecast], at now: Date) throws { try file.write(Self.kept(forecasts, at: now)) }

    /// The newest ones that still say something about the future.
    private static func kept(_ all: [String: TrailForecast], at now: Date) -> [String: TrailForecast] {
        let left = all.filter { $0.value.hours.last?.end ?? .distantPast > now }
        return Dictionary(uniqueKeysWithValues: left.sorted { ($0.value.readAt, $0.key) > ($1.value.readAt, $1.key) }.prefix(most).map { ($0.key, $0.value) })
    }
}
