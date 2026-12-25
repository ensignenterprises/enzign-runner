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
    /// The app's own id for a run it recorded. Nil for runs from elsewhere.
    public let recordedID: UUID?

    public init(
        id: UUID, activity: Activity, startedAt: Date, time: Double, distance: Double?, weather: Weather?,
        recordedID: UUID? = nil
    ) {
        self.id = id
        self.activity = activity
        self.startedAt = startedAt
        self.time = time
        self.distance = distance
        self.weather = weather
        self.recordedID = recordedID
    }

    /// A finished run that is still on the app's own shelf.
    public init(_ item: RecordingShelf.Item) {
        let recorder = item.recorder
        self.init(
            id: item.id, activity: recorder.activity, startedAt: recorder.startedAt,
            time: recorder.time(at: recorder.startedAt), distance: recorder.distance > 0 ? recorder.distance : nil,
            weather: nil, recordedID: item.id
        )
    }

    /// One page of the list, newest first: what Health has, and the app's own
    /// runs that aren't completely in Health yet.
    public static func page(
        _ health: [HealthRun], adding own: [HealthRun], before date: Date?, limit: Int
    ) -> [HealthRun] {
        // A run that is only partly in Health shows once, from the app's file.
        let shelved = Set(own.map(\.id))
        // Older ones belong to a later page.
        let oldest = health.count >= limit ? health.map(\.startedAt).min() : nil
        let fitting = own.filter { $0.startedAt < date ?? .distantFuture && $0.startedAt >= oldest ?? .distantPast }
        return (health.filter { $0.recordedID.map { !shelved.contains($0) } ?? true } + fitting)
            .sorted { $0.startedAt > $1.startedAt }
    }
}
