import Foundation

/// Runs that went the same way.
public struct MyRoute: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String?
    public let activity: Activity
    /// Meters, from the latest attempt with a known distance.
    public let meters: Double?
    /// Without the ones the owner took out.
    public let attempts: Attempts
    /// The ones taken out, newest first, to put them back.
    public let removed: [Attempt]
    /// The outline for a list, start and finish included, so only for the
    /// owner's own screen.
    public let outline: RouteShape?
    let naming: RunChoices.Naming
}

/// A hill that was climbed again and again.
public struct MyHill: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String?
    public let activity: Activity
    /// Meters from the start line to the finish line, and meters gained.
    public let meters: Double
    public let climb: Double
    public let attempts: Attempts
    let naming: RunChoices.Naming

    /// 0.05 is 5%.
    public var grade: Double { climb / meters }
}

/// The routes and hills to show, with names and without the runs taken out.
/// Make it again when the history, the found places or the choices change.
public struct MyPlaces: Equatable, Sendable {
    /// The most used first.
    public let routes: [MyRoute]
    public let hills: [MyHill]
    private let routeOfRun: [UUID: Int]
    private let hillsOfRun: [UUID: [Int]]

    public init() { (routes, hills, routeOfRun, hillsOfRun) = ([], [], [:], [:]) }

    public init(_ found: FoundPlaces, history: RunHistory, choices: RunChoices) {
        let runs = Dictionary(history.runs.map { ($0.id, $0) }) { first, _ in first }
        func ids(_ run: UUID) -> Set<UUID> { runs[run].map { history.copies(of: $0).everyID } ?? [run] }

        let isBefore: ((Attempts, UUID), (Attempts, UUID)) -> Bool = { a, b in
            (b.0.count, b.0.latest.startedAt, a.1.uuidString) < (a.0.count, a.0.latest.startedAt, b.1.uuidString)
        }

        // Routes.
        var drafts: [(route: FoundPlaces.Route, attempts: Attempts, removed: [Attempt], spots: [RunChoices.Spot])] = []
        for route in found.routes where route.runs.count > 1 {
            var kept: [Attempt] = [], removed: [Attempt] = [], spots: [RunChoices.Spot] = []
            for id in route.runs {
                guard let run = runs[id], let summary = history.summaries[id] else { continue }
                let attempt = Attempt(
                    run, time: summary.time ?? run.time, heartRate: summary.heartRate, start: 0, end: run.distance ?? 0
                )
                if choices.isOutOfRoute(history.copies(of: run)) {
                    removed.append(attempt)
                } else {
                    kept.append(attempt)
                    spots.append(RunChoices.Spot(runs: ids(id)))
                }
            }
            guard kept.count + removed.count > 1, let attempts = Attempts(kept) else { continue }
            drafts.append((route, attempts, removed.sorted { $0.startedAt > $1.startedAt }, spots))
        }
        drafts.sort { isBefore(($0.attempts, $0.route.id), ($1.attempts, $1.route.id)) }
        let routeNames = choices.names(for: drafts.map(\.spots))
        routes = zip(drafts, routeNames).map { draft, naming in
            let sketch = found.runs[draft.route.reference]?.sketch
            return MyRoute(
                id: draft.route.id, name: naming.name, activity: runs[draft.attempts.best.run]?.activity ?? .run,
                meters: draft.attempts.all.reversed().compactMap { runs[$0.run]?.distance }.first,
                attempts: draft.attempts, removed: draft.removed,
                outline: sketch.flatMap { RouteShape.whole([$0.points.map(\.place)]) }, naming: naming
            )
        }

        // Hills.
        var climbed: [(hill: FoundPlaces.Hill, attempts: Attempts, spots: [RunChoices.Spot])] = []
        for hill in Self.distinct(found.hills) {
            let attempts = hill.tries.compactMap { attempt in
                runs[attempt.run].map {
                    Attempt($0, time: attempt.time, heartRate: attempt.heartRate, start: attempt.start, end: attempt.end)
                }
            }
            guard attempts.count >= Self.fewestClimbs, let all = Attempts(attempts) else { continue }
            climbed.append((hill, all, all.all.map { RunChoices.Spot(runs: ids($0.run), part: $0.start...$0.end) }))
        }
        climbed.sort { isBefore(($0.attempts, $0.hill.id), ($1.attempts, $1.hill.id)) }
        let hillNames = choices.names(for: climbed.map(\.spots))
        hills = zip(climbed, hillNames).map { draft, naming in
            MyHill(
                id: draft.hill.id, name: naming.name, activity: draft.hill.activity,
                meters: draft.hill.line.length, climb: draft.hill.line.gain, attempts: draft.attempts, naming: naming
            )
        }

        routeOfRun = Dictionary(routes.enumerated().flatMap { index, route in route.attempts.all.map { ($0.run, index) } }) { first, _ in first }
        hillsOfRun = Dictionary(grouping: hills.enumerated().flatMap { index, hill in hill.attempts.all.map { ($0.run, index) } }, by: \.0)
            .mapValues { $0.map(\.1) }
    }

    /// The route a run is on. Use the copy of a run that counts, the first of
    /// `RunHistory.copies(of:)`.
    public func route(of run: UUID) -> MyRoute? { routeOfRun[run].map { routes[$0] } }
    public func hills(of run: UUID) -> [MyHill] { (hillsOfRun[run] ?? []).map { hills[$0] } }

    public func route(_ id: UUID) -> MyRoute? { routes.first { $0.id == id } }
    public func hill(_ id: UUID) -> MyHill? { hills.first { $0.id == id } }

    private static let fewestClimbs = 3

    /// Leaves out a hill that is mostly part of a longer one, unless it was
    /// climbed often enough without the rest.
    private static func distinct(_ hills: [FoundPlaces.Hill]) -> [FoundPlaces.Hill] {
        var kept: [(hill: FoundPlaces.Hill, tries: [UUID: FoundPlaces.Try])] = []
        for hill in hills.sorted(by: { $0.line.length > $1.line.length }) where hill.tries.count >= fewestClimbs {
            let isPart = kept.contains { other in
                let alone = hill.tries.count { own in
                    guard let long = other.tries[own.run] else { return true }
                    return min(own.end, long.end) - max(own.start, long.start) < 0.5 * (own.end - own.start)
                }
                return other.hill.activity == hill.activity && alone < fewestClimbs
            }
            if !isPart { kept.append((hill, Dictionary(hill.tries.map { ($0.run, $0) }) { first, _ in first })) }
        }
        return kept.map(\.hill)
    }
}
