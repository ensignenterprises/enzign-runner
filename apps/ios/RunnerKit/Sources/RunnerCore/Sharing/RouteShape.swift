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
        let visible = Self.visible(recording, key: key)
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

    /// The parts of a route that are safe to share, with real coordinates.
    static func visible(_ recording: RunRecording, key: PrivacyKey) -> [[RoutePoint]] {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        let route = recording.cleanRoute(clock)
        // The cleaned route can start late, so also hide the first and last raw points.
        let raw = recording.route.filter(\.isUsable).sorted { $0.time < $1.time }
        let centers = [route.first, route.last, raw.first, raw.last].compactMap { $0 }.map(key.center)
        // Big enough to cover the hidden distance after the center moves.
        let radius = hidden + PrivacyKey.shift.upperBound

        // Also hides the middle of a run that passes home again.
        var visible: [[RoutePoint]] = [[]]
        for point in route {
            if centers.contains(where: { $0.distance(to: point) <= radius }) {
                if !visible[visible.count - 1].isEmpty { visible.append([]) }
            } else {
                visible[visible.count - 1].append(point)
            }
        }
        return visible.filter { $0.count >= 2 }
    }
}
