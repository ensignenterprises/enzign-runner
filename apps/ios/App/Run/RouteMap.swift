import RunnerCore
import SwiftUI

/// What the maps of one run show, worked out once because a long hike has a
/// lot of places.
struct RouteMap: Sendable {
    struct Shading: Identifiable, Sendable {
        let metric: Metric
        let route: RouteShading

        var id: Metric { metric }
    }

    let track: RouteTrack
    /// What the route can be colored by.
    let shadings: [Shading]
    /// Nil when it isn't known where the runner was at each moment.
    let replay: RunReplay?
    /// The route with fewer points, for drawing.
    private let outline: [[RouteTrack.Place]]
    private let activity: Activity
    private let showsEnds: Bool

    /// Nil without a route. With a key, the area around the start and finish
    /// is left out.
    init?(_ recording: RunRecording, _ run: RunAnalysis, hidingEndsWith key: PrivacyKey? = nil) {
        guard let track = RouteTrack(recording, run, hidingEndsWith: key) else { return nil }
        self.track = track
        shadings = [Metric.pace, .heartRate, .elevation].compactMap { metric in
            RouteShading(track, points: run.points) { metric.value(at: $0) }.map { Shading(metric: metric, route: $0) }
        }
        replay = RunReplay(track, run)
        outline = track.lines.map { RouteTrack.simplified($0) }
        activity = recording.activity
        showsEnds = key == nil
    }

    /// The colored route, or one lit part of it with the rest dimmed.
    func lines(by metric: Metric, lighting stretch: Stretch?) -> [MapCanvas.Line] {
        if let stretch {
            let lit = track.part(from: stretch.start, to: stretch.end).map {
                MapCanvas.Line(places: RouteTrack.simplified($0), color: Theme.ink)
            }
            return casing + drawn(Theme.lineStrong, width: 3) + lit
        }
        guard let shading = shadings.first(where: { $0.metric == metric }) else { return casing + drawn(Theme.ink) }
        return casing + shading.route.pieces.map { piece -> MapCanvas.Line in
            guard let level = piece.level else {
                return MapCanvas.Line(places: piece.places, color: Theme.lineStrong, width: 2)
            }
            return MapCanvas.Line(places: piece.places, color: Theme.shades[level])
        }
    }

    /// The route in a replay: what is behind the runner is bright.
    func lines(upTo distance: Double) -> [MapCanvas.Line] {
        casing + drawn(Theme.lineStrong) + drawn(Theme.ink, end: distance)
    }

    /// The start, a hike's rests and highest point, and where the runner is.
    func markers(runner: RouteTrack.Place?) -> [MapCanvas.Marker] {
        var markers: [MapCanvas.Marker] = []
        if showsEnds, let start = track.lines.first?.first {
            markers.append(MapCanvas.Marker("start", at: start, .ring))
        }
        if activity == .hike {
            for (index, rest) in track.rests.enumerated() {
                markers.append(MapCanvas.Marker("rest-\(index)", at: rest.place, .icon("pause")))
            }
            if let highest = track.highest { markers.append(MapCanvas.Marker("highest", at: highest, .icon("mountain"))) }
        }
        if let runner { markers.append(MapCanvas.Marker("runner", at: runner, .dot)) }
        return markers
    }

    /// Goes under the route, so it can be read on any map.
    private var casing: [MapCanvas.Line] { drawn(Theme.paper, width: 8) }

    private func drawn(_ color: Color, width: CGFloat = 4.5, end: Double? = nil) -> [MapCanvas.Line] {
        outline.map { MapCanvas.Line(places: $0, color: color, width: width, end: end) }
    }
}

extension MapCanvas.Marker {
    fileprivate init(_ id: String, at place: RouteTrack.Place, _ style: Style) {
        self.init(id: id, latitude: place.latitude, longitude: place.longitude, style: style)
    }
}
