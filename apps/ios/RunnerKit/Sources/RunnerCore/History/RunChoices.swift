import Foundation

/// What the owner decided about their runs: the weekly goal, which efforts were
/// races and which records are wrong. Nothing here can be worked out again, so
/// it is saved apart from the run index.
///
/// Ask with every copy of a run, from `RunHistory.copies(of:)`. A choice made on
/// one of them then still counts when another device's copy takes its place.
public struct RunChoices: Codable, Equatable, Sendable {
    /// Nil until the first goal is set.
    public private(set) var goal: WeeklyGoal?
    /// Only the distance of the race itself. A faster kilometer on the way was
    /// still measured by GPS.
    private var races: Set<Records.Key> = []
    private var rejected: Set<Records.Key> = []

    public init() {}

    /// Reads each part by itself, so a damaged one can't take the others along.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        goal = try? values.decode(WeeklyGoal.self, forKey: .goal)
        races = (try? values.decode(Set<Records.Key>.self, forKey: .races)) ?? []
        rejected = (try? values.decode(Set<Records.Key>.self, forKey: .rejected)) ?? []
    }

    public mutating func setGoal(meters: Double, on date: Date = .now) {
        guard goal != nil else { return goal = WeeklyGoal(meters: meters, from: date) }
        goal?.set(meters: meters, on: date)
    }

    public func isRace(_ copies: [HealthRun], over distance: Double) -> Bool {
        !races.isDisjoint(with: copies.keys(over: distance))
    }

    public mutating func mark(_ copies: [HealthRun], over distance: Double, asRace isRace: Bool) {
        let keys = copies.keys(over: distance)
        if isRace { races.formUnion(keys) } else { races.subtract(keys) }
    }

    public func isRejected(_ copies: [HealthRun], over distance: Double) -> Bool {
        !rejected.isEmpty && !rejected.isDisjoint(with: copies.keys(over: distance))
    }

    /// Leaves a wrong record out. The run's other distances still count.
    public mutating func reject(_ copies: [HealthRun], over distance: Double) {
        rejected.formUnion(copies.keys(over: distance))
    }

    public mutating func restore(_ copies: [HealthRun], over distance: Double) {
        rejected.subtract(copies.keys(over: distance))
    }
}

extension [HealthRun] {
    /// A run recorded here gets a new id once Health has it. What was decided
    /// about it before then still counts.
    fileprivate func keys(over distance: Double) -> [Records.Key] {
        flatMap { [$0.id, $0.recordedID] }.compactMap { $0 }.map { Records.Key(run: $0, distance: distance) }
    }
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
