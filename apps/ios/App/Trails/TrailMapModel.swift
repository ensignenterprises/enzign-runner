import Observation
import RunnerCore

/// The map of the trails, around the phone or wherever it is moved to. It is
/// kept while other screens are open.
@MainActor @Observable
final class TrailMapModel {
    let trails: TrailsModel
    /// Made with the search, because it reads every trail's line.
    private(set) var lines: [MapCanvas.Line] = []
    private(set) var focus: [RouteTrack.Place] = []
    /// The trail that was tapped.
    private(set) var spot: TrailList.Found?
    /// The person moved the map, so it stays there and shows the trails there.
    private(set) var wasMoved = false
    /// Where the map was left, for when it is opened again.
    private(set) var camera: MapCanvas.Camera?
    /// Goes up when the map should frame the trails again.
    private(set) var version = 0
    private var found: [TrailList.Found] = []
    private var center: (latitude: Double, longitude: Double)?
    /// The search that the map was last framed for.
    private var framed: TrailsModel.Query?

    init(trails: TrailsModel) { self.trails = trails }

    /// It shows a place on the map, not where the phone is.
    var isElsewhere: Bool { wasMoved || center != nil }

    /// Everything but the text, which is for the list.
    var query: TrailsModel.Query {
        var filter = trails.filter
        filter.text = ""
        return trails.query(near: center ?? trails.whereabouts.fix.map { ($0.latitude, $0.longitude) }, for: filter)
    }

    /// Cancel it when the query changes.
    func search(_ query: TrailsModel.Query) async {
        guard trails.isLoaded else { return }
        let new = await trails.results(of: query)
        guard !Task.isCancelled else { return }
        found = new
        // Its name or line may be another by now.
        spot = spot.flatMap { old in new.first { $0.id == old.id } }
        // The saved ones can be anywhere, so the map goes there. Other choices
        // keep the place that someone moved it to.
        if let framed, query.showsSaved != framed.showsSaved { (wasMoved, center) = (false, nil) }
        let isNew = query.filter != framed?.filter || query.showsSaved != framed?.showsSaved
            || query.revision != framed?.revision || (framed?.latitude == nil && query.latitude != nil)
        if isNew {
            framed = query
            version += 1
        }
        draw()
    }

    func moved() {
        if !wasMoved { wasMoved = true }
    }

    /// The map came to rest somewhere else.
    func settled(latitude: Double, longitude: Double, camera: MapCanvas.Camera) {
        guard wasMoved else { return }
        center = (latitude, longitude)
        self.camera = camera
    }

    /// Back to the trails around the phone.
    func showNearMe() {
        (center, wasMoved, spot, framed) = (nil, false, nil, nil)
        version += 1
        draw()
    }

    /// Anywhere without a trail puts the last one away.
    func tap(latitude: Double, longitude: Double, reach: Double) {
        spot = TrailList.nearest(latitude: latitude, longitude: longitude, within: reach, among: found)
        draw()
    }

    private func draw() {
        focus = found.prefix(12).flatMap(\.trail.places)
        let others = found.filter { $0.id != spot?.id }.map(\.trail.places)
        lines = []
        if !others.isEmpty {
            lines.append(MapCanvas.Line(parts: others, color: Theme.paper, width: 5))
            lines.append(MapCanvas.Line(parts: others, color: spot == nil ? Theme.route : Theme.lineStrong, width: 2.5))
        }
        if let spot {
            lines.append(MapCanvas.Line(parts: [spot.trail.places], color: Theme.paper, width: 8))
            lines.append(MapCanvas.Line(parts: [spot.trail.places], color: Theme.route))
        }
    }
}
