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

    /// Returns nil when too little of the route is left to draw.
    public init?(_ route: [RoutePoint], hiding radius: Double = 200) {
        let usable = route.filter(\.isUsable).sorted { $0.time < $1.time }
        guard let start = usable.first, let finish = usable.last else { return nil }

        // Also hides the middle of a run that passes home again.
        var visible: [[RoutePoint]] = [[]]
        for point in usable {
            if point.distance(to: start) <= radius || point.distance(to: finish) <= radius {
                if visible[visible.count - 1].isEmpty == false { visible.append([]) }
            } else {
                visible[visible.count - 1].append(point)
            }
        }
        visible.removeAll { $0.count < 2 }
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
}
