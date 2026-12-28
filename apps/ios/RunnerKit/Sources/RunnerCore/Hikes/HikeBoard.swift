import Foundation

/// The map to draw a hike on is saved like the one around a trail, only that
/// no trail is there yet.
extension Trail {
    /// About 9 by 9 km around a place.
    public static func board(aroundLatitude latitude: Double, longitude: Double) -> Trail {
        board(along: [cross(latitude, longitude)])
    }

    /// Around everywhere some lines go, such as a recorded hike.
    public static func board(along lines: [[RouteTrack.Place]]) -> Trail {
        // Each its own, because MapLibre remembers what was in a file.
        Trail(id: "board/\(UUID().uuidString)", name: "Board", area: nil, isLoop: false, line: lines.flatMap { $0 })
    }

    /// The same board with the area around another place.
    public func board(withLatitude latitude: Double, longitude: Double) -> Trail {
        .board(along: [places, Self.cross(latitude, longitude)])
    }

    private static func cross(_ latitude: Double, _ longitude: Double) -> [RouteTrack.Place] {
        let up = 3000 / RouteTrack.Place.metersPerDegree, across = up / max(cos(latitude * .pi / 180), 0.01)
        return [(up, -across), (up, across), (0, 0), (-up, -across), (-up, across)].map {
            RouteTrack.Place(latitude: latitude + $0.0, longitude: longitude + $0.1, distance: 0, time: 0)
        }
    }
}

extension SavedTrail {
    /// Reads the paths and the heights out of its map.
    public func draft(read: TrailPacker.PictureReader) async throws -> HikeDraft {
        let tiles = TrailPacker.tiles(for: trail).filter { $0.zoom == PathNetwork.zoom }
        let network = try PathNetwork(await TileArchive(FileBytes(url: map)).tiles(tiles))
        var ground: GroundHeights?
        if let heights {
            let wanted = TrailPacker.groundTiles(for: trail), deepest = wanted.map(\.zoom).max()
            // The map works without them, so a hike only has no climb then.
            ground = try? await GroundHeights(TileArchive(FileBytes(url: heights)).tiles(wanted.filter { $0.zoom == deepest }), read: read)
        }
        return HikeDraft(on: network, ground: ground)
    }
}
