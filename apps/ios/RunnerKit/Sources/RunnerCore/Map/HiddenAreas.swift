import Foundation

/// The areas around starts and finishes that the map of every run can leave
/// out. Anyone can run past where another run started, so they count for all
/// runs together. It holds real coordinates and must never be shared.
struct HiddenAreas: Sendable {
    struct Area: Codable, Equatable, Sendable {
        var latitude: Double
        var longitude: Double
        /// Meters.
        var radius: Double

        fileprivate func meters(to place: RouteTrack.Place) -> Double {
            place.meters(toLatitude: latitude, longitude: longitude)
        }

        /// Whether a straight line gets inside. Asked millions of times, so it
        /// does without the slower math of `meters`.
        fileprivate func touches(_ a: RouteTrack.Place, _ b: RouteTrack.Place, metersPerDegreeEast east: Double) -> Bool {
            let north = RouteTrack.Place.metersPerDegree
            let ay = (a.latitude - latitude) * north, by = (b.latitude - latitude) * north
            guard min(ay, by) <= radius, max(ay, by) >= -radius else { return false }
            let ax = RouteTrack.Place.across(from: longitude, to: a.longitude) * east
            let dx = RouteTrack.Place.across(from: a.longitude, to: b.longitude) * east, dy = by - ay
            let length = dx * dx + dy * dy
            let share = length > 0 ? min(1, max(0, -(ax * dx + ay * dy) / length)) : 0
            return hypot(ax + share * dx, ay + share * dy) <= radius
        }
    }

    private struct Square: Hashable {
        let x: Double, y: Double
    }

    private let areas: [Area]

    /// Years of runs from one door would be thousands of areas, so those that
    /// begin within about 30 m of each other become one that covers them all.
    init(_ all: [Area]) {
        var merged: [Square: Area] = [:]
        for area in all {
            let square = Square(x: (area.longitude * 4000).rounded(.down), y: (area.latitude * 4000).rounded(.down))
            if let first = merged[square] {
                let away = hypot(
                    (area.latitude - first.latitude) * RouteTrack.Place.metersPerDegree,
                    (area.longitude - first.longitude) * RouteTrack.Place.metersPerDegree
                )
                merged[square]?.radius = max(first.radius, away + area.radius)
            } else {
                merged[square] = area
            }
        }
        areas = Array(merged.values)
    }

    /// What is left of a route. Nil when all of it is hidden.
    func cut(_ track: RouteTrack) -> RouteTrack? {
        RouteTrack(lines: track.lines.flatMap(cut))
    }

    private func cut(_ line: [RouteTrack.Place]) -> [[RouteTrack.Place]] {
        guard let first = line.first else { return [] }
        let reach = line.map { first.meters(toLatitude: $0.latitude, longitude: $0.longitude) }.max() ?? 0
        let near = areas.filter { $0.meters(to: first) <= $0.radius + reach + 100 }
            .map { ($0, RouteTrack.Place.metersPerDegree * cos($0.latitude * .pi / 180)) }
        func isHidden(_ a: RouteTrack.Place, _ b: RouteTrack.Place) -> Bool {
            near.contains { area, east in area.touches(a, b, metersPerDegreeEast: east) }
        }
        var parts: [[RouteTrack.Place]] = [], open: [RouteTrack.Place] = []
        for place in line {
            // The way to it can be hidden when neither end is.
            if let last = open.last, isHidden(last, place) {
                parts.append(open)
                open = []
            }
            if !open.isEmpty || !isHidden(place, place) { open.append(place) }
        }
        return parts + [open]
    }
}
