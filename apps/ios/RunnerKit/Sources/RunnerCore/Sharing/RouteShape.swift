import Foundation

/// The only outline a shared picture takes. It can't be made without leaving out
/// the start and finish, so nobody can pass a whole route by mistake.
public struct SharedOutline: Equatable, Sendable {
    public let shape: RouteShape

    /// Nil when too little of the route is left to draw.
    public init?(_ recording: RunRecording, key: PrivacyKey) {
        guard let shape = RouteShape(recording, key: key) else { return nil }
        self.shape = shape
    }
}

/// The outline of a route, without coordinates or scale. A shared picture needs
/// a `SharedOutline`.
public struct RouteShape: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        /// From 0 to 1, left to right.
        public var x: Double
        /// From 0 to 1, top to bottom.
        public var y: Double
    }

    /// Lines to draw. Hidden parts leave gaps between them.
    public let lines: [[Point]]

    /// Without everything near the start and finish. Returns nil when too little
    /// of the route is left to draw.
    init?(_ recording: RunRecording, key: PrivacyKey) {
        self.init(drawing: Self.visible(recording, key: key))
    }

    /// The whole route, start and finish included. Only for the owner's own
    /// screen; never put it in anything shared.
    public static func whole(_ recording: RunRecording) -> RouteShape? {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        // Nobody knows the way during a pause, so don't draw one.
        var lines: [[RoutePoint]] = []
        for point in recording.cleanRoute(clock) {
            if let last = lines.last?.last, !clock.hasPause(from: last.time, to: point.time) {
                lines[lines.count - 1].append(point)
            } else {
                lines.append([point])
            }
        }
        return RouteShape(drawing: lines.filter { $0.count >= 2 })
    }

    /// The same for a route that is already on a map.
    static func whole(_ lines: [[RouteTrack.Place]]) -> RouteShape? {
        RouteShape(drawing: lines.map { line in
            line.map {
                RoutePoint(time: $0.time, latitude: $0.latitude, longitude: $0.longitude, altitude: 0, accuracy: 0, altitudeAccuracy: 0)
            }
        })
    }

    private init?(drawing visible: [[RoutePoint]]) {
        let all = visible.flatMap { $0 }
        guard let west = all.map(\.longitude).min(), let east = all.map(\.longitude).max(),
              let south = all.map(\.latitude).min(), let north = all.map(\.latitude).max()
        else { return nil }

        // A degree of longitude is shorter away from the equator.
        let squeeze = cos((south + north) / 2 * .pi / 180)
        let width = (east - west) * squeeze, height = north - south
        let size = max(width, height)
        guard size > 0 else { return nil }
        let left = (1 - width / size) / 2, top = (1 - height / size) / 2
        lines = Self.thinned(visible).map { line in
            line.map { point in
                Point(
                    x: left + (point.longitude - west) * squeeze / size,
                    y: top + (north - point.latitude) / size
                )
            }
        }
    }

    /// About 400 points are enough for a picture. Keeps one at least every
    /// 150 m, and both ends of every GPS gap, so skipping points can't cut far
    /// into a hidden circle.
    static func thinned(_ lines: [[RoutePoint]]) -> [[RoutePoint]] {
        let stride = max(1, lines.reduce(0) { $0 + $1.count } / 400)
        return lines.map { line in
            var kept: [RoutePoint] = [], skipped = 0, traveled = 0.0
            for (index, point) in line.enumerated() {
                if index > 0 { traveled += line[index - 1].distance(to: point) }
                skipped += 1
                let isEnd = index == 0 || index == line.count - 1
                let isAtGap = !isEnd && (line[index - 1].distance(to: point) > 20 || line[index + 1].distance(to: point) > 20)
                guard isEnd || isAtGap || skipped >= stride || traveled >= 150 else { continue }
                kept.append(point)
                skipped = 0
                traveled = 0
            }
            return kept
        }
    }

    /// The parts of a route that are safe to share, with real coordinates.
    static func visible(_ recording: RunRecording, key: PrivacyKey) -> [[RoutePoint]] {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        let route = recording.cleanRoute(clock)
        let hidden = HiddenPlaces(recording, route: route, clock: clock, key: key)

        // Also hides the middle of a run that passes home again.
        var visible: [[RoutePoint]] = [[]]
        for point in route {
            let isHidden = hidden.contains(point)
            // A line across a GPS gap can cross a circle that no point is in.
            let crosses = visible[visible.count - 1].last.map { last in
                last.distance(to: point) > 20 && hidden.touches(lineFrom: last, to: point)
            } ?? false
            if isHidden || crosses, !visible[visible.count - 1].isEmpty { visible.append([]) }
            if !isHidden { visible[visible.count - 1].append(point) }
        }
        return visible.filter { $0.count >= 2 }
    }
}
