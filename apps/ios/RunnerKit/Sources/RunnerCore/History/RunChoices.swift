import Foundation

/// What the owner decided about their runs: the weekly goal, which efforts were
/// races, which records are wrong, the names of routes and hills, and which
/// runs aren't part of a route. Nothing here can be worked out again, so it is
/// saved apart from the run index.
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
    private var names: [PlaceName] = []
    private var outOfRoute: Set<UUID> = []

    public init() {}

    /// Reads each part by itself, so a damaged one can't take the others along.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        goal = try? values.decode(WeeklyGoal.self, forKey: .goal)
        races = (try? values.decode(Set<Records.Key>.self, forKey: .races)) ?? []
        rejected = (try? values.decode(Set<Records.Key>.self, forKey: .rejected)) ?? []
        names = (try? values.decode([PlaceName].self, forKey: .names)) ?? []
        outOfRoute = (try? values.decode(Set<UUID>.self, forKey: .outOfRoute)) ?? []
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

    // MARK: Routes and hills

    public func isOutOfRoute(_ copies: [HealthRun]) -> Bool {
        !outOfRoute.isEmpty && !outOfRoute.isDisjoint(with: copies.everyID)
    }

    /// Takes a run out of its route, or puts it back. Always leave one in, or
    /// the route is gone and nothing can be put back.
    public mutating func take(_ copies: [HealthRun], outOfRoute isOut: Bool) {
        if isOut { outOfRoute.formUnion(copies.everyID) } else { outOfRoute.subtract(copies.everyID) }
    }

    /// An empty name removes it.
    public mutating func name(_ route: MyRoute, _ name: String) { set(name, for: route.naming) }
    public mutating func name(_ hill: MyHill, _ name: String) { set(name, for: hill.naming) }

    private mutating func set(_ name: String, for naming: Naming) {
        names.removeAll { $0.id == naming.id }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        names.append(PlaceName(id: UUID(), name: name, spots: Self.saved(naming.spots)))
    }

    /// Adds the runs that joined since a route or hill got its name. The first
    /// ones can be deleted, and the name would go with them.
    public mutating func keepNames(of places: MyPlaces) {
        for naming in places.routes.map(\.naming) + places.hills.map(\.naming) where naming.isSure {
            guard let index = names.firstIndex(where: { $0.id == naming.id }) else { continue }
            let known = Set(names[index].spots.map(\.run))
            names[index].spots += Self.saved(naming.spots).filter { !known.contains($0.run) }
        }
    }

    private static func saved(_ spots: [Spot]) -> [PlaceName.Spot] {
        spots.flatMap { spot in spot.runs.sorted { $0.uuidString < $1.uuidString }.map { PlaceName.Spot(run: $0, part: spot.part) } }
    }

    /// The name of each place, given the runs that were there. A route or hill
    /// can be found again from another run, so a name belongs to its runs and
    /// goes to the place that has the most of them. Of two hills that share a
    /// part, that is the one that fits better.
    func names(for places: [[Spot]]) -> [Naming] {
        var claims: [(votes: Double, name: Int, place: Int, isSure: Bool)] = []
        for (index, name) in names.enumerated() {
            let spots = Dictionary(grouping: name.spots, by: \.run)
            for (place, all) in places.enumerated() {
                let votes = all.compactMap { spot in
                    spot.runs.flatMap { spots[$0] ?? [] }.map { $0.overlap(with: spot.part) }.max()
                }.filter { $0 >= 0.5 }
                let sum = votes.reduce(0, +)
                if sum > 0 { claims.append((sum, index, place, isSure: sum >= 0.8 * Double(votes.count))) }
            }
        }
        // Of two names, the newer one.
        claims.sort { ($0.votes, $0.name, $1.place) > ($1.votes, $1.name, $0.place) }
        var naming = places.map { Naming(id: nil, name: nil, spots: $0) }, given: Set<Int> = []
        for claim in claims where naming[claim.place].id == nil && !given.contains(claim.name) {
            naming[claim.place].id = names[claim.name].id
            naming[claim.place].name = names[claim.name].name
            naming[claim.place].isSure = claim.isSure
            given.insert(claim.name)
        }
        return naming
    }

    /// One attempt on a route or hill, for finding its name.
    struct Spot: Equatable, Sendable {
        /// Every id the run has or had.
        var runs: Set<UUID>
        /// Meters from the start of the run. Nil for a route.
        var part: ClosedRange<Double>?
    }

    /// What it takes to change the name of a place.
    struct Naming: Equatable, Sendable {
        var id: UUID?
        var name: String?
        var spots: [Spot]
        /// Whether the name was given to this very place, and not to a longer or
        /// shorter hill that is gone.
        var isSure = false
    }

    private struct PlaceName: Codable, Equatable, Sendable {
        struct Spot: Codable, Equatable, Sendable {
            var run: UUID
            /// Meters from the start of the run. Nil for a route.
            var part: ClosedRange<Double>?

            /// How much of the longer one both have, from 0 to 1.
            func overlap(with other: ClosedRange<Double>?) -> Double {
                guard let part, let other else { return part == nil && other == nil ? 1 : 0 }
                let shared = min(part.upperBound, other.upperBound) - max(part.lowerBound, other.lowerBound)
                let longer = max(part.upperBound - part.lowerBound, other.upperBound - other.lowerBound)
                return longer > 0 ? max(0, shared / longer) : 0
            }
        }

        var id: UUID
        var name: String
        var spots: [Spot]
    }
}

extension [HealthRun] {
    /// A run recorded here gets a new id once Health has it.
    var everyID: Set<UUID> { Set(flatMap { [$0.id, $0.recordedID] }.compactMap { $0 }) }

    /// What was decided about a run under its old id still counts.
    fileprivate func keys(over distance: Double) -> [Records.Key] {
        everyID.map { Records.Key(run: $0, distance: distance) }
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
