import Foundation

/// Something that stands out about one run.
public enum Finding: Hashable, Sendable {
    /// The run holds a personal record.
    case record(Records.Record, isRace: Bool)
    /// By the id of a `MyRoute` or `MyHill`.
    case route(UUID, rank: Int, count: Int)
    case hill(UUID, rank: Int, count: Int)
    /// Beats a minute lower than usual at the same pace on the same route.
    case calmerHeart(UUID, lower: Double)
}

/// What stands out about each run, by fixed rules. Make it again when anything
/// in it changes, and only once every run was read: an older run can still turn
/// out to be faster.
public struct Findings: Sendable {
    public static let most = 3

    public let history: RunHistory
    public let places: MyPlaces
    private let records: Records
    private let hikeRecords: Records
    private let choices: RunChoices

    /// Runs and hikes each have their own records.
    public init(
        _ history: RunHistory, places: MyPlaces, records: Records, hikeRecords: Records = Records([]), choices: RunChoices
    ) {
        self.history = history
        self.places = places
        self.records = records
        self.hikeRecords = hikeRecords
        self.choices = choices
    }

    /// The same for only the runs or only the hikes, for looking back on them.
    public func only(_ activity: Activity) -> Findings {
        Findings(history.only(activity), places: places, records: records, hikeRecords: hikeRecords, choices: choices)
    }

    /// Up to three, the best one first. Empty when nothing stands out. Works
    /// with any copy of a run.
    public func of(_ run: HealthRun) -> [Finding] {
        guard let run = history.copies(of: run).first else { return [] }
        return Array([record(run), route(run), hill(run), heart(run)].compactMap { $0 }.prefix(Self.most))
    }

    /// The best finding of several runs. Nil when none stands out.
    public func best(of runs: [HealthRun]) -> (run: HealthRun, finding: Finding)? {
        runs.compactMap { run in of(run).first.map { (run: run, finding: $0) } }
            .min { a, b in
                let (first, second) = (a.finding.order, b.finding.order)
                // Of two equal ones, the newer.
                return first == second ? a.run.startedAt > b.run.startedAt : first < second
            }
    }

    /// The longest main one it holds. The first run over a distance beat nobody.
    private func record(_ run: HealthRun) -> Finding? {
        let records = run.activity == .hike ? hikeRecords : records
        for distance in records.held(by: run.id).reversed() where BestEffort.mainDistances.contains(distance) {
            let all = records.all(distance)
            guard let own = all.first, all.contains(where: { $0.startedAt < own.startedAt }) else { continue }
            return .record(own, isRace: choices.isRace(history.copies(of: run), over: distance))
        }
        return nil
    }

    private func route(_ run: HealthRun) -> Finding? {
        guard let route = places.route(of: run.id), let own = route.attempts.attempt(of: run.id),
              route.attempts.standsOut(own) else { return nil }
        return .route(route.id, rank: route.attempts.rank(of: own), count: route.attempts.count)
    }

    /// The best rank, and of two hills with the same one, the one climbed more.
    private func hill(_ run: HealthRun) -> Finding? {
        places.hills(of: run.id).compactMap { hill -> (rank: Int, hill: MyHill)? in
            guard let own = hill.attempts.attempt(of: run.id), hill.attempts.standsOut(own) else { return nil }
            return (rank: hill.attempts.rank(of: own), hill: hill)
        }
        .min { ($0.rank, $1.hill.attempts.count) < ($1.rank, $0.hill.attempts.count) }
        .map { .hill($0.hill.id, rank: $0.rank, count: $0.hill.attempts.count) }
    }

    private func heart(_ run: HealthRun) -> Finding? {
        guard let route = places.route(of: run.id), let own = route.attempts.attempt(of: run.id) else { return nil }
        return route.attempts.calmerHeart(in: own).map { .calmerHeart(route.id, lower: $0) }
    }
}

extension Finding {
    /// The smallest is the best: records by distance, then ranks among the most
    /// attempts.
    fileprivate var order: (Int, Double, Int) {
        switch self {
        case .record(let record, _): (0, -record.effort.distance, 0)
        case .route(_, let rank, let count): (1, Double(rank), -count)
        case .hill(_, let rank, let count): (2, Double(rank), -count)
        case .calmerHeart(_, let lower): (3, -lower, 0)
        }
    }
}
