import Foundation

/// What one run adds to the records, the climb and the big map. It is saved,
/// because working it out means reading the whole run from Health.
public struct RunSummary: Codable, Equatable, Sendable {
    /// Goes up with every change to the analysis or to what is saved. Older
    /// summaries are then made again.
    public static let currentVersion = 1

    /// The run as it was when it was read.
    public internal(set) var run: HealthRun
    /// Meters. Nil when the height isn't known.
    public let climb: Double?
    /// Seconds, without pauses and a hike's rests.
    public let movingTime: Double
    public let efforts: [BestEffort]
    public let hasRoute: Bool

    var version: Int
    /// See `LightRoute.knowsEnds`.
    let knowsEnds: Bool
    let isIndoor: Bool
    var readAt: Date

    /// The route comes apart from the rest, because only the map needs it.
    static func make(
        _ run: HealthRun, from recording: RunRecording, key: PrivacyKey?, version: Int, at now: Date
    ) -> (summary: RunSummary, route: LightRoute?) {
        let analysis = RunAnalysis(recording)
        let route = LightRoute(recording, analysis, key: key)
        let summary = RunSummary(
            run: run, climb: analysis.total.gain, movingTime: analysis.total.movingTime,
            efforts: analysis.bestEfforts(), hasRoute: route != nil, version: version,
            knowsEnds: route?.knowsEnds ?? true, isIndoor: recording.isIndoor, readAt: now
        )
        return (summary, route)
    }

    /// Whether another app or the watch changed the run since. Sums from Health
    /// can differ by a hair each time.
    func isOutdated(by now: HealthRun) -> Bool {
        run.activity != now.activity || (run.distance == nil) != (now.distance == nil)
            || abs((run.distance ?? 0) - (now.distance ?? 0)) > 1 || abs(run.time - now.time) > 1
            || abs(run.startedAt.timeIntervalSince(now.startedAt)) > 1
    }

    /// A watch sends the route after the run itself, so one without a route
    /// that was read within a day may still get it.
    var mayGetRoute: Bool {
        !hasRoute && !isIndoor && readAt.timeIntervalSince(run.startedAt) < run.time + 86_400
    }

    /// Whether nothing changed but the time it was read.
    func saysTheSame(as other: Self) -> Bool {
        var other = other
        other.readAt = readAt
        return self == other
    }
}
