import Foundation

/// One square of a web map. Zoom 0 is the whole world, and each zoom after
/// that cuts every square into four.
public struct MapTile: Hashable, Sendable {
    public let zoom: Int
    public let x: Int
    public let y: Int

    public init(zoom: Int, x: Int, y: Int) {
        (self.zoom, self.x, self.y) = (zoom, x, y)
    }

    init(zoom: Int, latitude: Double, longitude: Double) {
        let side = Double(1 << zoom), place = Self.position(latitude: latitude, longitude: longitude)
        func index(_ share: Double) -> Int { min(max(Int((share * side).rounded(.down)), 0), 1 << zoom - 1) }
        self.init(zoom: zoom, x: index(place.x), y: index(place.y))
    }

    /// From 0 to 1 across the world, west to east and north to south.
    static func position(latitude: Double, longitude: Double) -> (x: Double, y: Double) {
        let angle = min(max(latitude, -85.05), 85.05) * .pi / 180
        return ((longitude + 180) / 360, (1 - asinh(tan(angle)) / .pi) / 2)
    }

    static func place(x: Double, y: Double) -> (latitude: Double, longitude: Double) {
        (atan(sinh(.pi * (1 - 2 * y))) * 180 / .pi, x * 360 - 180)
    }

    /// Its number in a map archive, which follows a curve so that neighbors
    /// are close together in the file.
    var number: UInt64 {
        var number: UInt64 = 0
        for smaller in 0..<zoom { number += 1 << (2 * UInt64(smaller)) }
        var (x, y) = (x, y), side = (1 << zoom) / 2
        while side > 0 {
            let right = x & side > 0 ? 1 : 0, down = y & side > 0 ? 1 : 0
            number += UInt64(side) * UInt64(side) * UInt64((3 * right) ^ down)
            if down == 0 {
                if right == 1 { (x, y) = (side - 1 - (x & (side - 1)), side - 1 - (y & (side - 1))) }
                (x, y) = (y, x)
            }
            side >>= 1
        }
        return number
    }

    /// Every tile within `margin` meters of a line. For a short trail that is a
    /// whole rectangle, and for a long one only the way along it.
    static func around(_ lines: [[RouteTrack.Place]], zooms: ClosedRange<Int>, margin: Double) -> Set<MapTile> {
        zooms.reduce(into: []) { all, zoom in
            let tiles = near(lines, zoom: zoom, margin: margin), columns = tiles.map(\.x), rows = tiles.map(\.y)
            guard let left = columns.min(), let right = columns.max(), let top = rows.min(), let bottom = rows.max() else { return }
            if (right - left + 1) * (bottom - top + 1) <= 2 * tiles.count {
                for x in left...right { for y in top...bottom { all.insert(MapTile(zoom: zoom, x: x, y: y)) } }
            } else {
                all.formUnion(tiles)
            }
        }
    }

    private static func near(_ lines: [[RouteTrack.Place]], zoom: Int, margin: Double) -> Set<MapTile> {
        var tiles = Set<MapTile>()
        for line in lines {
            var last: RouteTrack.Place?
            for place in line {
                // Points can be further apart than a tile is wide.
                let steps = last.map { Int($0.meters(toLatitude: place.latitude, longitude: place.longitude) / max(margin, 1)) } ?? 0
                for step in 0...steps {
                    let share = Double(step + 1) / Double(steps + 1)
                    let at = last?.moved(share, towards: place) ?? place
                    let up = margin / RouteTrack.Place.metersPerDegree
                    let across = up / max(cos(at.latitude * .pi / 180), 0.01)
                    let first = MapTile(zoom: zoom, latitude: at.latitude + up, longitude: at.longitude - across)
                    let end = MapTile(zoom: zoom, latitude: at.latitude - up, longitude: at.longitude + across)
                    guard first.x <= end.x else { continue }
                    for x in first.x...end.x {
                        for y in first.y...end.y { tiles.insert(MapTile(zoom: zoom, x: x, y: y)) }
                    }
                }
                last = place
            }
        }
        return tiles
    }
}
