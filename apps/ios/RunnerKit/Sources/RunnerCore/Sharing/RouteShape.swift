import Foundation

/// The outline of a route for a shared picture. It has no coordinates or scale,
/// and everything near the start and finish is left out.
public struct RouteShape: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        /// From 0 to 1, left to right.
        public var x: Double
        /// From 0 to 1, top to bottom.
        public var y: Double
    }

    /// Lines to draw. Hidden parts leave gaps between them.
    public let lines: [[Point]]

    /// How far from the start and finish the route is always hidden, in meters.
    static let hidden = 200.0

    /// Returns nil when too little of the route is left to draw.
    public init?(_ recording: RunRecording, key: PrivacyKey) {
        self.init(drawing: Self.visible(recording, key: key))
    }

    /// The whole route, start and finish included. Only for the owner's own
    /// screen; never put it in anything shared.
    public static func whole(_ recording: RunRecording) -> RouteShape? {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        return RouteShape(drawing: [recording.cleanRoute(clock)])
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
        let stride = max(1, all.count / 400)
        lines = visible.map { line in
            line.enumerated()
                .filter { $0.offset % stride == 0 || $0.offset == line.count - 1 }
                .map { _, point in
                    Point(
                        x: left + (point.longitude - west) * squeeze / size,
                        y: top + (north - point.latitude) / size
                    )
                }
        }
    }

    /// A circle that nothing shared may enter.
    private struct Hidden {
        let center: RoutePoint
        let radius: Double

        func contains(_ point: RoutePoint) -> Bool { center.distance(to: point) <= radius }
        func touches(lineFrom a: RoutePoint, to b: RoutePoint) -> Bool {
            center.distance(toLineFrom: a, to: b) <= radius
        }
    }

    /// The parts of a route that are safe to share, with real coordinates.
    static func visible(_ recording: RunRecording, key: PrivacyKey) -> [[RoutePoint]] {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        let route = recording.cleanRoute(clock)
        let circles = hiddenCircles(recording, route: route, clock: clock, key: key)

        // Also hides the middle of a run that passes home again.
        var visible: [[RoutePoint]] = [[]]
        for point in route {
            let isHidden = circles.contains { $0.contains(point) }
            // A line across a GPS gap can cross a circle that no point is in.
            let crosses = visible[visible.count - 1].last.map { last in
                last.distance(to: point) > 20 && circles.contains { $0.touches(lineFrom: last, to: point) }
            } ?? false
            if isHidden || crosses, !visible[visible.count - 1].isEmpty { visible.append([]) }
            if !isHidden { visible[visible.count - 1].append(point) }
        }
        return visible.filter { $0.count >= 2 }
    }

    private static func hiddenCircles(
        _ recording: RunRecording, route: [RoutePoint], clock: ActiveClock, key: PrivacyKey
    ) -> [Hidden] {
        let usable = recording.route.filter(\.isUsable).sorted { $0.time < $1.time }
        guard let first = usable.first, let last = usable.last else { return [] }
        // Covers the hidden distance after the center moves, plus 25 m because
        // the drawn line skips points and can cut a corner.
        let radius = hidden + PrivacyKey.shift.upperBound + 25
        // GPS can lock on late or drop out early, away from the real start or finish.
        let startRadius = radius + furthest(recording, from: 0, to: first.time)
        let finishRadius = radius + furthest(recording, from: last.time, to: recording.elapsed)

        // A bad fix can't be told from a good one, so hide around every usable
        // point in the first and last minute of GPS.
        let firstMinute = clock.active(first.time) + 60, lastMinute = clock.active(last.time) - 60
        let starts = usable.filter { clock.active($0.time) <= firstMinute } + route.prefix(1)
        let finishes = usable.filter { clock.active($0.time) >= lastMinute } + route.suffix(1)
        return starts.map { Hidden(center: key.center(near: $0), radius: startRadius) }
            + finishes.map { Hidden(center: key.center(near: $0), radius: finishRadius) }
    }

    /// The most someone can have moved between two times: the measured
    /// distance, and 12 m/s wherever nothing was measured.
    private static func furthest(_ recording: RunRecording, from start: Double, to end: Double) -> Double {
        guard end > start else { return 0 }
        let samples = recording.distance.filter { $0.span.start < end && $0.span.end > start }
        let measured = Coverage(samples.map(\.span), joining: 1, until: recording.elapsed)
            .pieces(from: start, to: end).reduce(0) { $0 + $1.end - $1.start }
        return samples.reduce(0) { $0 + $1.amount } + 12 * max(0, end - start - measured)
    }
}
