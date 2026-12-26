import Foundation

/// The routes and hills found in all runs so far. It is kept on disk, so a new
/// run is compared only with these and not with years of runs. What the owner
/// decided about them is in `RunChoices`; ask `MyPlaces` for what to show.
///
/// It holds real coordinates and must never be shared.
public struct FoundPlaces: Codable, Equatable, Sendable {
    /// Goes up with every change to how routes and hills are found.
    static let currentVersion = 1

    /// The course of a run in few places: enough to rule out most other runs,
    /// and to draw it in a list.
    struct Sketch: Codable, Equatable, Sendable {
        static let count = 64
        /// Evenly spaced along the way, as `RunTrace.packed`. Stops add points to
        /// a trace, so counting those would shift everything after them.
        private let packed: Data
        let length: Double

        init(_ trace: RunTrace) {
            let points = trace.points, begin = points[0].distance, whole = points[points.count - 1].distance - begin
            var index = 0
            packed = RunTrace.packed((0..<Self.count).map { number in
                let meters = begin + whole * Double(number) / Double(Self.count - 1)
                while index < points.count - 1, points[index].distance < meters - RunTrace.step / 2 { index += 1 }
                return points[index]
            })
            length = trace.length
        }

        var points: [RunTrace.Point] { RunTrace.unpacked(packed) }

        /// Whether the closer look of `TraceMatch` is worth it.
        func mayMatch(_ other: Self) -> Bool {
            guard TraceMatch.hasSameLength(length, other.length) else { return false }
            let a = points, b = other.points
            // The start can be 100 m further on, and what follows as well.
            let most = 200 + 0.03 * length
            return a.count == b.count && zip(a, b).allSatisfy { $0.meters(to: $1) <= most }
        }

        /// Whether the run came near a line.
        func comesNear(_ gate: HillLine.Gate) -> Bool {
            let reach = 150 + length / Double(Self.count) / 2
            let up = reach / RouteTrack.Place.metersPerDegree, wide = up / max(0.01, cos(gate.latitude * .pi / 180))
            let points = points
            return zip(points, points.dropFirst()).contains { a, b in
                let right = RouteTrack.Place.across(from: gate.longitude, to: a.longitude)
                let on = right + RouteTrack.Place.across(from: a.longitude, to: b.longitude)
                return min(a.latitude, b.latitude) - up <= gate.latitude && gate.latitude <= max(a.latitude, b.latitude) + up
                    && min(right, on) <= wide && max(right, on) >= -wide
            }
        }
    }

    struct Run: Codable, Equatable, Sendable {
        /// When it was read, to notice when it was read again.
        var readAt: Date
        var startedAt: Date
        var activity: Activity
        var sketch: Sketch
    }

    struct Route: Codable, Equatable, Sendable {
        let id: UUID
        /// Every run is compared with the first one, so a route can't wander
        /// off through many small differences.
        var reference: UUID
        var runs: [UUID]
    }

    struct Hill: Codable, Equatable, Sendable {
        let id: UUID
        /// The run that fixed the two lines.
        var reference: UUID
        let activity: Activity
        let line: HillLine
        /// The fastest time of each run.
        var tries: [Try]

        /// Saves the fastest clean time of a run.
        fileprivate mutating func time(_ run: UUID, _ trace: RunTrace) {
            tries.removeAll { $0.run == run }
            guard let best = line.crossings(in: trace).filter(\.isClean).min(by: { $0.time < $1.time }) else { return }
            tries.append(Try(run: run, start: best.start, end: best.end, time: best.time, heartRate: best.heartRate))
        }
    }

    struct Try: Codable, Equatable, Sendable {
        var run: UUID
        /// Meters from the start of the run.
        var start: Double
        var end: Double
        var time: Double
        var heartRate: Double?
    }

    private(set) var version = currentVersion
    private(set) var runs: [UUID: Run] = [:]
    private(set) var routes: [Route] = []
    private(set) var hills: [Hill] = []
    /// New runs, and those that lost the one their route or hill was made from,
    /// until they were compared.
    private var looseOnRoutes: Set<UUID> = []
    private var looseOnHills: Set<UUID> = []

    public init() {}

    /// Finds what is new since the last time. `read` gives nil for a run whose
    /// trace is lost, and throws when nothing can be read right now. What was
    /// done until then is kept. Returns the lost ones, to read them again.
    mutating func update(with history: RunHistory, reading read: (UUID) throws -> RunTrace?) throws -> [UUID] {
        var lost: Set<UUID> = [], cache: [UUID: RunTrace] = [:]
        func trace(_ id: UUID) throws -> RunTrace? {
            if let trace = cache[id] { return trace }
            guard let trace = try read(id) else {
                lost.insert(id)
                return nil
            }
            // Years of runs don't all fit in memory.
            if cache.count >= 400 { cache = [:] }
            cache[id] = trace
            return trace
        }

        let current = history.runs.compactMap { run in
            history.summaries[run.id].flatMap { $0.hasTrace == true ? (run: run, readAt: $0.readAt) : nil }
        }
        for (run, _) in current { if let old = run.recordedID, old != run.id { rename(old, to: run.id) } }
        let readAt = Dictionary(current.map { ($0.run.id, $0.readAt) }) { first, _ in first }
        remove(runs.filter { readAt[$0.key] != $0.value.readAt }.map(\.key))

        for (run, readAt) in current.reversed() where runs[run.id] == nil {
            if Task.isCancelled { break }
            guard let trace = try trace(run.id) else { continue }
            runs[run.id] = Run(readAt: readAt, startedAt: run.startedAt, activity: run.activity, sketch: Sketch(trace))
            looseOnRoutes.insert(run.id)
            looseOnHills.insert(run.id)
            try compare(run.id, reading: trace(_:))
        }
        for id in oldestFirst(looseOnRoutes.union(looseOnHills)) { try compare(id, reading: trace(_:)) }
        return Array(lost)
    }

    /// The run stays loose when something can't be read, and is compared the
    /// next time.
    private mutating func compare(_ id: UUID, reading read: (UUID) throws -> RunTrace?) throws {
        let trace = try read(id)
        if looseOnRoutes.contains(id) {
            if let trace { try addToRoute(id, trace, reading: read) }
            looseOnRoutes.remove(id)
        }
        if looseOnHills.contains(id) {
            if let trace { try addToHills(id, trace, reading: read) }
            looseOnHills.remove(id)
        }
    }

    // MARK: Routes

    private mutating func addToRoute(_ id: UUID, _ trace: RunTrace, reading read: (UUID) throws -> RunTrace?) throws {
        guard let run = runs[id], trace.isComplete, !routes.contains(where: { $0.runs.contains(id) }) else { return }
        var best: (index: Int, away: Double)?
        for (index, route) in routes.enumerated() {
            guard let other = runs[route.reference], other.activity == run.activity, other.sketch.mayMatch(run.sketch),
                  let reference = try read(route.reference), let match = TraceMatch.isSameWay(reference, trace),
                  match.meanAway < best?.away ?? .infinity else { continue }
            best = (index, match.meanAway)
        }
        if let best {
            routes[best.index].runs.append(id)
        } else {
            routes.append(Route(id: UUID(), reference: id, runs: [id]))
        }
    }

    // MARK: Hills

    private mutating func addToHills(_ id: UUID, _ trace: RunTrace, reading read: (UUID) throws -> RunTrace?) throws {
        guard let run = runs[id] else { return }
        for index in hills.indices where hills[index].activity == run.activity
            && run.sketch.comesNear(hills[index].line.start) && run.sketch.comesNear(hills[index].line.finish) {
            hills[index].time(id, trace)
        }
        for climb in trace.climbs {
            guard let line = HillLine(climb, of: trace) else { continue }
            // Compares the hills and not what this run crossed, because it can
            // miss a line by a few meters. Part of a longer hill, or a longer
            // one around it, is another hill. `MyPlaces` picks which to show.
            let isKnown = hills.contains { hill in
                hill.activity == run.activity && line.shares(0.8 * max(line.length, hill.line.length), with: hill.line)
            }
            guard !isKnown else { continue }
            var hill = Hill(id: UUID(), reference: id, activity: run.activity, line: line, tries: [])
            hill.time(id, trace)
            // Earlier runs may have gone up there without it counting as a hill.
            for (other, known) in runs where other != id && known.activity == run.activity
                && known.sketch.comesNear(line.start) && known.sketch.comesNear(line.finish) {
                if let trace = try read(other) { hill.time(other, trace) }
            }
            hills.append(hill)
        }
    }

    // MARK: Changes

    private mutating func remove(_ ids: [UUID]) {
        let gone = Set(ids)
        guard !gone.isEmpty else { return }
        for id in gone { runs[id] = nil }
        for index in routes.indices { routes[index].runs.removeAll(where: gone.contains) }
        for index in hills.indices { hills[index].tries.removeAll { gone.contains($0.run) } }
        for route in routes where gone.contains(route.reference) { looseOnRoutes.formUnion(route.runs) }
        for hill in hills where gone.contains(hill.reference) { looseOnHills.formUnion(hill.tries.map(\.run)) }
        routes.removeAll { gone.contains($0.reference) }
        hills.removeAll { gone.contains($0.reference) }
        looseOnRoutes.subtract(gone)
        looseOnHills.subtract(gone)
    }

    /// Health gives a run recorded here a new id.
    private mutating func rename(_ old: UUID, to new: UUID) {
        guard let run = runs[old], runs[new] == nil else { return }
        runs[old] = nil
        runs[new] = run
        for index in routes.indices {
            if routes[index].reference == old { routes[index].reference = new }
            routes[index].runs = routes[index].runs.map { $0 == old ? new : $0 }
        }
        for index in hills.indices {
            if hills[index].reference == old { hills[index].reference = new }
            for at in hills[index].tries.indices where hills[index].tries[at].run == old { hills[index].tries[at].run = new }
        }
        if looseOnRoutes.remove(old) != nil { looseOnRoutes.insert(new) }
        if looseOnHills.remove(old) != nil { looseOnHills.insert(new) }
    }

    private func oldestFirst(_ ids: Set<UUID>) -> [UUID] {
        ids.sorted { (runs[$0]?.startedAt ?? .distantPast) < (runs[$1]?.startedAt ?? .distantPast) }
    }
}
