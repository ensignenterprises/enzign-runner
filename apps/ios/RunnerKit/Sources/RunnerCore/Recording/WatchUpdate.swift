import Foundation

/// A live update from the paired Watch. Energy is cumulative since the Watch
/// joined. Heart rate has its own timestamp and can arrive more than once.
public struct WatchUpdate: Codable, Equatable, Sendable {
    public var launchedAt: Date?
    public var date: Date
    public var pulseDate: Date?
    public var bpm: Double?
    public var calories: Double?

    public init(launchedAt: Date? = nil, date: Date, pulseDate: Date?, bpm: Double?, calories: Double?) {
        self.launchedAt = launchedAt
        self.date = date
        self.pulseDate = pulseDate
        self.bpm = bpm
        self.calories = calories
    }
}
