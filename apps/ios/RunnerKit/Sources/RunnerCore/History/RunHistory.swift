import Foundation

/// Every run at one moment, with what the run index knows about them so far.
public struct RunHistory: Sendable {
    /// How far the index is. Runs that can't be read count as done, or it
    /// would never end.
    public struct Progress: Equatable, Sendable {
        public var done = 0
        public var total = 0

        public var isFinished: Bool { done >= total }

        /// Goes up each time twice as many runs are done. For work that is too
        /// slow to do again after every run.
        public var doublings: Int { Int.bitWidth - done.leadingZeroBitCount }
    }

    /// Every run and hike, newest first, also when two devices saved the same one.
    public internal(set) var all: [HealthRun] = []
    /// The same without duplicates, for everything that adds up.
    public internal(set) var runs: [HealthRun] = []
    /// Every copy of the runs that were saved more than once, by the id of each.
    /// The one that counts comes first.
    var copies: [UUID: [HealthRun]] = [:]
    /// By the id of the run. A run that wasn't read yet has none, and neither
    /// has a duplicate.
    public internal(set) var summaries: [UUID: RunSummary] = [:]
    public internal(set) var progress = Progress()
    /// Goes up when anything above changed, except the progress.
    public internal(set) var revision = 0

    public init() {}

    /// The same with only the runs or only the hikes in everything that adds up.
    public func only(_ activity: Activity) -> RunHistory {
        var history = self
        history.all.removeAll { $0.activity != activity }
        history.runs.removeAll { $0.activity != activity }
        return history
    }

    /// Also finds a run by the id it had before Health took it over.
    public func run(_ id: UUID) -> HealthRun? { all.first { $0.id == id } ?? all.first { $0.recordedID == id } }

    /// The one that counts, then the duplicates of it. Works with any of them.
    public func copies(of run: HealthRun) -> [HealthRun] { copies[run.id] ?? [run] }

    /// Meters climbed in a period. Nil when no run there has a known climb.
    public func climb(in span: DateInterval) -> Double? {
        let climbs = runs.filter { span.start <= $0.startedAt && $0.startedAt < span.end }
            .compactMap { summaries[$0.id]?.climb }
        return climbs.isEmpty ? nil : climbs.reduce(0, +)
    }

    /// Runs and hikes each have their own.
    public func records(_ choices: RunChoices, of activity: Activity = .run) -> Records {
        Records(runs.filter { $0.activity == activity }.compactMap { run in
            guard let efforts = summaries[run.id]?.efforts else { return nil }
            return Records.Entry(
                run: run.id, startedAt: run.startedAt,
                efforts: efforts.filter { !choices.isRejected(copies(of: run), over: $0.distance) }
            )
        })
    }

    /// The efforts left out of the records, newest first, to bring them back.
    public func rejected(_ choices: RunChoices, of activity: Activity = .run) -> [Records.Record] {
        runs.filter { $0.activity == activity }.flatMap { run in
            (summaries[run.id]?.efforts ?? []).filter { choices.isRejected(copies(of: run), over: $0.distance) }
                .map { Records.Record(run: run.id, startedAt: run.startedAt, effort: $0) }
        }
    }

    /// The run or hike that went the farthest.
    public func longest(_ activity: Activity) -> (run: HealthRun, meters: Double)? {
        most(activity) { $0.distance }.flatMap { $0.amount > 0 ? (run: $0.run, meters: $0.amount) : nil }
    }

    /// The one that moved for the most seconds. A long lunch on a hike doesn't
    /// count, so this leaves out hikes that don't tell when they rested.
    public func longestTime(_ activity: Activity) -> (run: HealthRun, seconds: Double)? {
        most(activity) { run in
            summaries[run.id].flatMap { activity == .hike && $0.hasRide == nil ? nil : $0.movingTime }
        }.flatMap { $0.amount > 0 ? (run: $0.run, seconds: $0.amount) : nil }
    }

    /// The one that climbed the most meters.
    public func mostClimb(_ activity: Activity) -> (run: HealthRun, meters: Double)? {
        most(activity) { summaries[$0.id]?.climb }.flatMap { $0.amount > 0 ? (run: $0.run, meters: $0.amount) : nil }
    }

    /// The one that got the highest above the sea, which can be below it.
    public func highest(_ activity: Activity) -> (run: HealthRun, meters: Double)? {
        most(activity) { summaries[$0.id]?.highest }.map { (run: $0.run, meters: $0.amount) }
    }

    /// The first of two equal ones holds it. One with a drive home in it would
    /// win everything, so it doesn't count.
    private func most(_ activity: Activity, _ amount: (HealthRun) -> Double?) -> (run: HealthRun, amount: Double)? {
        runs.filter { $0.activity == activity && summaries[$0.id]?.hasRide != true }
            .compactMap { run in amount(run).map { (run: run, amount: $0) } }
            .max { ($0.amount, $1.run.startedAt) < ($1.amount, $0.run.startedAt) }
    }

    /// The week that went the farthest.
    public func biggestWeek(calendar: Calendar = .current) -> (week: DateInterval, meters: Double)? {
        // The first of two equal weeks holds it.
        runs.weeks(calendar: calendar).filter { $0.value > 0 }
            .max { ($0.value, $1.key) < ($1.value, $0.key) }.map { (week: $0.key, meters: $0.value) }
    }

    public var oldest: HealthRun? { all.last }
}
