import Observation
import RunnerCore
import SwiftUI

/// The map of every run. It is kept while other screens are open, and made
/// again only when the runs or the filter change.
@MainActor @Observable
final class MapModel {
    /// A finished map, with what it was made from.
    struct Drawing: Sendable {
        struct Way: Sendable {
            let level: VisitMap.Level
            let parts: [[RouteTrack.Place]]
        }

        let filter: VisitFilter
        /// Of the history.
        let revision: Int
        let map: VisitMap
        let streets: [VisitMap.Line]
        /// The same streets, one line for each level.
        let ways: [Way]
        let opening: [RouteTrack.Place]
        /// The ones with a route, newest first.
        let runs: [HealthRun]

        /// In the colors of now, because the map outlives a change of the theme.
        var lines: [MapCanvas.Line] { ways.map { MapCanvas.Line(parts: $0.parts, color: $0.level.color, width: $0.level.width) } }
    }

    /// What the list below the map shows.
    enum Shelf { case runs, routes, hills }

    var filter: VisitFilter
    private(set) var shelf = Shelf.runs
    /// The street that was tapped.
    private(set) var spot: VisitMap.Spot?
    /// The person moved the map, so it stays where they left it.
    private(set) var wasMoved = false
    /// Where the map was left, for when it is opened again.
    private(set) var camera: MapCanvas.Camera?
    /// Goes up with each new map.
    private(set) var version = 0
    private var drawing: Drawing?

    /// Shows only the runs or only the hikes at first.
    init(_ activity: Activity) { filter = VisitFilter(showsRuns: activity == .run, showsHikes: activity == .hike) }

    /// Nil until there is one. Once starts and finishes should be hidden, a map
    /// that still has them is never shown.
    var shown: Drawing? {
        drawing.flatMap { filter.hidesEnds && !$0.filter.hidesEnds ? nil : $0 }
    }

    /// The runs that passed the tapped street, or all on the map. The list stays
    /// while a map without starts and finishes is made.
    var runs: [HealthRun] {
        guard let drawing else { return [] }
        guard let spot else { return drawing.runs }
        let ids = Set(spot.runs)
        return drawing.runs.filter { ids.contains($0.id) }
    }

    /// The routes or hills of the runs on the map.
    func places(in all: MyPlaces) -> [MyPlace] {
        let ids = Set((drawing?.runs ?? []).map(\.id))
        let places = shelf == .routes ? all.routes.map(MyPlace.route) : all.hills.map(MyPlace.hill)
        return places.filter { place in place.attempts.all.contains { ids.contains($0.run) } }
    }

    /// Makes a new map if something changed. Cancel it when that happens again.
    func update(from history: HistoryModel) async {
        let known = history.history, filter = filter
        // Zero means that nothing was loaded yet, not that there are no runs.
        guard known.revision > 0, drawing?.filter != filter || drawing?.revision != known.revision else { return }
        guard let new = await Self.draw(filter, known, with: history), !Task.isCancelled else { return }
        if drawing?.filter != filter { wasMoved = false }
        drawing = new
        version += 1
        // Gone when none of the runs there are on the new map.
        spot = spot.flatMap {
            new.map.spot(nearLatitude: $0.latitude, longitude: $0.longitude, within: 30, on: new.streets)
        }
    }

    func moved() {
        if !wasMoved { wasMoved = true }
    }

    func settled(_ camera: MapCanvas.Camera) {
        if wasMoved { self.camera = camera }
    }

    /// Anywhere without a street shows all runs again.
    func tap(latitude: Double, longitude: Double, reach: Double) {
        spot = shown.flatMap {
            $0.map.spot(nearLatitude: latitude, longitude: longitude, within: reach, on: $0.streets)
        }
        // The runs that passed there are the answer to a tap.
        if spot != nil { shelf = .runs }
    }

    func showAll() { spot = nil }

    /// Goes back to the runs when it is on already.
    func toggle(_ choice: Shelf) {
        shelf = shelf == choice ? .runs : choice
        spot = nil
    }

    /// Off the main thread, because years of runs take a while. Nil once nobody
    /// waits for it anymore.
    private nonisolated static func draw(
        _ filter: VisitFilter, _ known: RunHistory, with history: HistoryModel
    ) async -> Drawing? {
        let runs = filter.runs(in: known.runs)
        let map = await history.visitMap(of: runs, hidingEnds: filter.hidesEnds)
        guard !Task.isCancelled else { return nil }
        let streets = map.lines(), ids = Set(map.ids)
        guard !Task.isCancelled else { return nil }
        return Drawing(
            filter: filter, revision: known.revision, map: map, streets: streets,
            // The ones passed most often go on top.
            ways: VisitMap.Level.allCases.compactMap { level in
                let parts = streets.filter { $0.level == level }.map(\.places)
                return parts.isEmpty ? nil : Drawing.Way(level: level, parts: parts)
            },
            opening: map.opening(of: streets), runs: runs.filter { ids.contains($0.id) }
        )
    }
}

extension VisitMap.Level {
    var color: Color { Theme.visits[rawValue] }
    var width: CGFloat { [2.3, 3.1, 3.9, 4.7][rawValue] }
}
