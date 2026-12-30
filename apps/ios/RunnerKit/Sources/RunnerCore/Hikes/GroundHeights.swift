import Foundation

/// How high the ground is, from the elevation tiles of a saved map.
public struct GroundHeights: Sendable {
    private let zoom: Int
    private let tiles: [MapTile: Contours.Ground]

    /// Pictures by tile. Only the deepest zoom counts. Nil when none can be read.
    public init?(_ pictures: [MapTile: Data], read: TrailPacker.PictureReader) {
        guard let zoom = pictures.keys.map(\.zoom).max() else { return nil }
        self.zoom = zoom
        tiles = pictures.filter { $0.key.zoom == zoom }.compactMapValues { read($0).flatMap(Contours.Ground.init) }
        if tiles.isEmpty { return nil }
    }

    init(_ tiles: [MapTile: Contours.Ground], zoom: Int) { (self.tiles, self.zoom) = (tiles, zoom) }

    /// Meters above the sea, between the four closest readings. Nil beyond the
    /// edge of the map.
    func height(latitude: Double, longitude: Double) -> Double? {
        let side = Contours.Ground.side, across = Double(side << zoom)
        let place = MapTile.position(latitude: latitude, longitude: longitude)
        // A reading is for the middle of its square.
        let x = place.x * across - 0.5, y = place.y * across - 0.5, column = Int(x.rounded(.down)), row = Int(y.rounded(.down))
        func reading(_ column: Int, _ row: Int) -> Double? {
            guard column >= 0, row >= 0 else { return nil }
            let tile = MapTile(zoom: zoom, x: column / side, y: row / side)
            return tiles[tile].map { Double($0.heights[row % side * side + column % side]) }
        }
        guard let a = reading(column, row), let b = reading(column + 1, row), let c = reading(column, row + 1),
              let d = reading(column + 1, row + 1) else { return nil }
        let right = x - Double(column), down = y - Double(row)
        return (a * (1 - right) + b * right) * (1 - down) + (c * (1 - right) + d * right) * down
    }
}

extension Trail {
    /// Measures a line the way tools/trails does, so that a hike has the same
    /// numbers here as in the list. Nil when it is too short.
    static func measured(
        id: String, name: String, area: String?, notes: String?, line: [RouteTrack.Place], ground: GroundHeights?
    ) -> Trail? {
        let line = withDistances(line)
        guard let first = line.first, let last = line.last, (400...longest).contains(last.distance) else { return nil }
        let isLoop = first.meters(toLatitude: last.latitude, longitude: last.longitude) < 30 && last.distance > 500
        let count = max(1, Int((last.distance / 20).rounded())), track = RouteTrack(lines: [line])
        let found = (0...count).compactMap { index -> Double? in
            track?.place(at: last.distance * Double(index) / Double(count)).flatMap { ground?.height(latitude: $0.latitude, longitude: $0.longitude) }
        }
        var climb: Double?, descent: Double?, level: Level?, heights: [Double] = []
        if found.count == count + 1 {
            let smooth = smoothed(found), (up, down) = climbs(smooth)
            (climb, descent) = (up.rounded(), down.rounded())
            level = Self.level(distance: isLoop ? last.distance : 2 * last.distance, climb: isLoop ? up : up + down)
            // One for each kilometer of a long one, or mountains would look like a single hill.
            let samples = min(512, max(64, Int((last.distance / 1000).rounded())))
            heights = smooth.count > samples
                ? (0..<samples).map { smooth[Int((Double($0 * (smooth.count - 1)) / Double(samples - 1)).rounded())].rounded() }
                : smooth.map { $0.rounded() }
        }
        return Trail(
            id: id, name: name, area: area, isLoop: isLoop, climb: climb, descent: descent, level: level, heights: heights, notes: notes,
            distance: last.distance, line: RouteTrack.simplified(line)
        )
    }

    static func withDistances(_ line: [RouteTrack.Place]) -> [RouteTrack.Place] {
        var places: [RouteTrack.Place] = []
        for var place in line {
            place.distance = places.last.map { $0.distance + $0.meters(toLatitude: place.latitude, longitude: place.longitude) } ?? 0
            places.append(place)
        }
        return places
    }

    /// The elevation model is coarser than a trail on a slope is wide.
    private static func smoothed(_ values: [Double]) -> [Double] {
        values.indices.map { index in
            let near = min(4, index, values.count - 1 - index)
            var sum = 0.0, weights = 0.0
            for offset in -near...near {
                let weight = Double(near + 1 - abs(offset))
                sum += weight * values[index + offset]
                weights += weight
            }
            return sum / weights
        }
    }

    /// Meters up and down. Smaller bumps than 5 m are map error.
    private static func climbs(_ heights: [Double]) -> (up: Double, down: Double) {
        let turns = Elevation.turns(in: heights, noise: 5)
        return zip(turns, turns.dropFirst()).reduce(into: (0, 0)) { sum, leg in
            let change = heights[leg.1] - heights[leg.0]
            if change > 0 { sum.0 += change } else { sum.1 -= change }
        }
    }

    /// By the formula of Shenandoah National Park.
    private static func level(distance: Double, climb: Double) -> Level {
        let score = (2 * climb / 0.3048 * distance / 1609.344).squareRoot()
        return score < 50 ? .easy : score < 100 ? .moderate : .hard
    }
}
