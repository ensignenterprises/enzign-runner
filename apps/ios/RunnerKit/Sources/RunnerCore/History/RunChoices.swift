import Foundation

/// What the owner decided about their runs: the weekly goal, which runs were
/// races and which records are wrong. Nothing here can be worked out again, so
/// it is saved apart from the run index.
public struct RunChoices: Codable, Equatable, Sendable {
    /// Nil until the first goal is set.
    public private(set) var goal: WeeklyGoal?
    private var races: Set<UUID> = []
    private var rejected: Set<Records.Rejection> = []

    public init() {}

    /// Reads each part by itself, so a damaged one can't take the others along.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        goal = try? values.decode(WeeklyGoal.self, forKey: .goal)
        races = (try? values.decode(Set<UUID>.self, forKey: .races)) ?? []
        rejected = (try? values.decode(Set<Records.Rejection>.self, forKey: .rejected)) ?? []
    }

    public mutating func setGoal(meters: Double, on date: Date = .now) {
        guard goal != nil else { return goal = WeeklyGoal(meters: meters, from: date) }
        goal?.set(meters: meters, on: date)
    }

    public func isRace(_ run: HealthRun) -> Bool { !races.isDisjoint(with: run.names) }

    public mutating func mark(_ run: HealthRun, asRace isRace: Bool) {
        if isRace { races.insert(run.id) } else { races.subtract(run.names) }
    }

    public func isRejected(_ run: HealthRun, over distance: Double) -> Bool {
        run.names.contains { rejected.contains(Records.Rejection(run: $0, distance: distance)) }
    }

    /// Leaves a wrong record out. The run's other distances still count.
    public mutating func reject(_ run: HealthRun, over distance: Double) {
        rejected.insert(Records.Rejection(run: run.id, distance: distance))
    }

    public mutating func restore(_ run: HealthRun, over distance: Double) {
        for name in run.names { rejected.remove(Records.Rejection(run: name, distance: distance)) }
    }
}

extension HealthRun {
    /// A run recorded here gets a new id once Health has it. What was decided
    /// about it before then still counts.
    fileprivate var names: [UUID] { [id, recordedID].compactMap { $0 } }
}

/// Where the choices are kept.
public struct RunChoicesFile: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Throws when the file is there but can't be read right now. Don't save
    /// then, because that would replace choices nobody has seen.
    public func load() throws -> RunChoices {
        switch try file.read() {
        case .value(let choices): return choices
        case .missing: return RunChoices()
        case .damaged:
            // Keep it, in case it can still be repaired by hand.
            let aside = url.appendingPathExtension("damaged")
            try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            return RunChoices()
        }
    }

    public func save(_ choices: RunChoices) throws { try file.write(choices) }

    private var file: SavedFile<RunChoices> { SavedFile(url: url) }
}
