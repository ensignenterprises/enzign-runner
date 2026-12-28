/// The weather saved with a run. Nothing here is looked up online; what is to
/// come at a trail is a `TrailForecast`.
public struct Weather: Codable, Hashable, Sendable {
    public enum Condition: String, Codable, Sendable {
        case clear, cloudy, fog, rain, snow, storm, wind
    }

    /// Celsius.
    public var temperature: Double?
    /// From 0 to 1.
    public var humidity: Double?
    public var condition: Condition?

    /// Returns nil when there is nothing to show. Humidity may be a fraction or
    /// a percentage: Apple's Workout app saves 59% as 59, not 0.59.
    public init?(temperature: Double?, humidity: Double?, condition: Condition? = nil) {
        guard temperature != nil || humidity != nil || condition != nil else { return nil }
        self.temperature = temperature
        self.humidity = humidity.map { min(max($0 > 1 ? $0 / 100 : $0, 0), 1) }
        self.condition = condition
    }
}
