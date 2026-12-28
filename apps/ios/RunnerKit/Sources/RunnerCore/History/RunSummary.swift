import Foundation

/// What one run adds to the records, the climb and the big map. It is saved,
/// because working it out means reading the whole run from Health.
public struct RunSummary: Codable, Equatable, Sendable {
    /// Goes up with every change to the analysis or to what is saved. Older
    /// summaries are then made again.
    public static let currentVersion = 4

    /// What a map that hides starts and finishes leaves out, of this run and of
    /// any other that passes there. Real coordinates, so never share them.
    struct Ends: Codable, Equatable, Sendable {
        var areas: [HiddenAreas.Area] = []
        /// Nobody can say where the run started, so all of it is hidden.
        var isUnknown = false
    }

    /// The run as it was when it was read.
    public internal(set) var run: HealthRun
    /// Meters. Nil when the height isn't known.
    public let climb: Double?
    /// Meters above the sea at the highest point. Nil when the height isn't
    /// known, and in a summary from before version 3.
    public let highest: Double?
    /// Seconds, without pauses and a hike's rests.
    public let movingTime: Double
    public let efforts: [BestEffort]
    public let hasRoute: Bool
    /// Running seconds, exactly as the run's own page shows them. Nil in a
    /// summary from before version 2.
    let time: Double?
    let heartRate: Double?
    /// Whether there is a `RunTrace` to compare with other runs.
    let hasTrace: Bool?
    /// Whether a part of it was in a car or the like. Nil when nothing says how
    /// it moved, and in a summary from before version 3.
    let hasRide: Bool?

    var version: Int
    /// Nil when the phone's privacy key couldn't be read.
    let ends: Ends?
    let isIndoor: Bool
    var readAt: Date

    /// What is saved for a run, in three files, because most screens need only
    /// the summary.
    struct Parts: Sendable {
        var summary: RunSummary
        /// For the map of every run.
        var route: LightRoute?
        /// For finding routes and hills.
        var trace: RunTrace?
    }

    static func make(
        _ run: HealthRun, from recording: RunRecording, key: PrivacyKey?, version: Int, at now: Date
    ) -> Parts {
        let analysis = RunAnalysis(recording), track = RouteTrack(recording, analysis)
        let route = track.map(LightRoute.init), trace = track.flatMap { RunTrace($0, analysis) }
        let summary = RunSummary(
            run: run, climb: analysis.total.gain, highest: analysis.highest, movingTime: analysis.total.movingTime,
            efforts: analysis.bestEfforts(), hasRoute: route != nil, time: analysis.total.time,
            heartRate: analysis.total.averageHeartRate, hasTrace: trace != nil, hasRide: analysis.hasRide, version: version,
            ends: route == nil ? Ends() : key.map { Ends(recording, key: $0) }, isIndoor: recording.isIndoor, readAt: now
        )
        return Parts(summary: summary, route: route, trace: trace)
    }

    /// Whether another app or the watch changed the run since. Sums from Health
    /// can differ by a hair each time.
    func isOutdated(by now: HealthRun) -> Bool {
        run.activity != now.activity || (run.distance == nil) != (now.distance == nil)
            || abs((run.distance ?? 0) - (now.distance ?? 0)) > 1 || abs(run.time - now.time) > 1
            || abs(run.startedAt.timeIntervalSince(now.startedAt)) > 1
    }

    /// Whether a route is missing that Health may still have.
    var lacksRoute: Bool { !hasRoute && !isIndoor }

    /// A watch sends the route after the run itself, so one that was read
    /// without it within a day of showing up may still get it. Runs that were
    /// old by then came with Health, and there can be hundreds of those.
    func mayGetRoute(firstSeen: Date) -> Bool {
        lacksRoute && readAt.timeIntervalSince(firstSeen) < 86_400
            && firstSeen.timeIntervalSince(run.startedAt) < 30 * 86_400
    }

    /// Whether nothing changed but the time it was read.
    func saysTheSame(as other: Self) -> Bool {
        var other = other
        other.readAt = readAt
        return self == other
    }
}

extension RunSummary.Ends {
    init(_ recording: RunRecording, key: PrivacyKey) {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        let hidden = HiddenPlaces(recording, route: recording.cleanRoute(clock), clock: clock, key: key)
        isUnknown = hidden.isUnknown
        areas = hidden.circles.map {
            HiddenAreas.Area(latitude: $0.center.latitude, longitude: $0.center.longitude, radius: $0.radius)
        }
    }
}
