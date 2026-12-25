import Foundation

/// A run or hike in the list, before its details are loaded.
public struct HealthRun: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let activity: Activity
    public let startedAt: Date
    /// Running seconds, pauses left out.
    public let time: Double
    public let distance: Double?
    public let weather: Weather?

    public init(
        id: UUID, activity: Activity, startedAt: Date, time: Double, distance: Double?, weather: Weather?
    ) {
        self.id = id
        self.activity = activity
        self.startedAt = startedAt
        self.time = time
        self.distance = distance
        self.weather = weather
    }
}
