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
    /// The same in short pieces, for the line that grows during a replay.
    private let pieces: [[RouteTrack.Place]]
    private let activity: Activity

    /// Nil without a route. With a key, the area around the start and finish
    /// is left out.
    init?(_ recording: RunRecording, _ run: RunAnalysis, hidingEndsWith key: PrivacyKey? = nil) {
        guard let track = RouteTrack(recording, run, hidingEndsWith: key) else { return nil }
        self.track = track
        shadings = [Metric.pace, .heartRate, .elevation].compactMap { metric in
            RouteShading(track, points: run.points) { metric.value(at: $0) }.map { Shading(metric: metric, route: $0) }
        }
        replay = RunReplay(track, run)
        let outline = track.lines.map { RouteTrack.simplified($0) }
        self.outline = outline
        // At most about 60, so an all-day hike doesn't become hundreds of lines.
        let length = max(200, run.total.distance / 60)
        pieces = outline.flatMap { RouteTrack.pieces($0, every: length) }
        activity = recording.activity
    }

    /// The route between two distances, such as for one row of a table. Work it
    /// out once, because it reads the whole route.
    func part(from start: Double, to end: Double) -> [[RouteTrack.Place]] {
        track.part(from: start, to: end).map { RouteTrack.simplified($0) }
    }

    /// The colored route, or one lit part of it with the rest dimmed.
    func lines(by metric: Metric, lighting lit: [[RouteTrack.Place]]?) -> [MapCanvas.Line] {
        if let lit {
            let dimmed = [casing, whole(Theme.lineStrong, width: 3)]
            // The part can be inside the hidden area or a GPS gap.
            return lit.isEmpty ? dimmed : dimmed + [MapCanvas.Line(parts: lit, color: Theme.ink)]
        }
        guard let shading = shadings.first(where: { $0.metric == metric }) else { return [casing, whole(Theme.ink)] }
        // One line for each shade, because a long hike changes shade hundreds of times.
        var lines = [casing]
        let unknown = shading.route.parts(at: nil)
        if !unknown.isEmpty { lines.append(MapCanvas.Line(parts: unknown, color: Theme.lineStrong, width: 2)) }
        for level in Theme.shades.indices {
            let parts = shading.route.parts(at: level)
            if !parts.isEmpty { lines.append(MapCanvas.Line(parts: parts, color: Theme.shades[level])) }
        }
        return lines
    }

    /// The route in a replay: what is behind the runner is bright. With a part,
    /// such as one hill, only of that.
    func lines(upTo distance: Double, along part: [[RouteTrack.Place]]?) -> [MapCanvas.Line] {
        [casing, whole(Theme.lineStrong)]
            + (part ?? pieces).map { MapCanvas.Line(places: $0, color: Theme.ink, end: distance) }
    }

    /// The start, a hike's rests and highest point, and where the runner is.
    func markers(runner: RouteTrack.Place?, label: String? = nil) -> [MapCanvas.Marker] {
        var markers: [MapCanvas.Marker] = []
        if let start = track.start { markers.append(MapCanvas.Marker("start", at: start, .ring)) }
        if activity == .hike {
            for (index, rest) in track.rests.enumerated() {
                var marker = MapCanvas.Marker("rest-\(index)", at: rest.place, .icon("pause"))
                marker.isAside = track.isAtTheTop(rest)
                markers.append(marker)
            }
            if let highest = track.highest { markers.append(MapCanvas.Marker("highest", at: highest, .icon("mountain"))) }
        }
        if let runner { markers.append(MapCanvas.Marker("runner", at: runner, .dot, label: label)) }
        return markers
    }

    /// Goes under the route, so it can be read on any map.
    private var casing: MapCanvas.Line { whole(Theme.paper, width: 8) }

    private func whole(_ color: Color, width: CGFloat = 4.5) -> MapCanvas.Line {
        MapCanvas.Line(parts: outline, color: color, width: width)
    }
}

extension MapCanvas.Marker {
    init(_ id: String, at place: RouteTrack.Place, _ style: Style, label: String? = nil) {
        self.init(id: id, latitude: place.latitude, longitude: place.longitude, style: style, label: label)
    }
}
