import Foundation

/// Gets the map around one trail and saves it for offline. The phone does the
/// work: it takes only the tiles it needs out of the region's map, and draws
/// the contour lines itself.
public struct TrailPacker: Sendable {
    /// A picture of the ground's heights, or nil when there is none.
    public typealias HeightSource = @Sendable (MapTile) async throws -> Data?
    /// The colors of a picture as red, green, blue and alpha, row by row.
    public typealias PictureReader = @Sendable (Data) -> [UInt8]?

    private let map: TileArchive
    private let heights: HeightSource
    private let read: PictureReader

    public init(map: any ByteSource, heights: @escaping HeightSource, read: @escaping PictureReader) {
        self.map = TileArchive(map)
        self.heights = heights
        self.read = read
    }

    /// How far around the trail the map goes, in meters: far for the way there,
    /// closer for every path.
    private static let far = (zooms: 9...11, margin: 5000.0), close = (zooms: 12...15, margin: reach)
    static let reach = 1500.0
    /// About 14 m from one height to the next in New Hampshire.
    private static let ground = (zooms: 10...13, margin: reach)
    /// More tiles than this are too much for a phone to download and draw. Of
    /// the ground's finest ones that is about 400 km of trail.
    private static let mostTiles = 4000, mostGround = 250

    /// The tiles of the region's map that go with a trail. Without the finest
    /// ones the map of a trail across a state still has its paths.
    static func tiles(for trail: Trail) -> Set<MapTile> {
        let lines = [trail.places] + trail.sidePlaces
        var tiles = MapTile.around(lines, zooms: far.zooms, margin: far.margin)
            .union(MapTile.around(lines, zooms: close.zooms, margin: close.margin))
        while tiles.count > mostTiles, let deepest = tiles.map(\.zoom).max(), deepest > close.zooms.lowerBound {
            tiles = tiles.filter { $0.zoom < deepest }
        }
        return tiles
    }

    /// The ground of a trail across a whole state is coarser, so that it fits.
    static func groundTiles(for trail: Trail) -> Set<MapTile> {
        var tiles = MapTile.around([trail.places], zooms: ground.zooms, margin: ground.margin)
        while let deepest = tiles.map(\.zoom).max(), deepest > ground.zooms.lowerBound,
              tiles.count(where: { $0.zoom == deepest }) > mostGround {
            tiles = tiles.filter { $0.zoom < deepest }
        }
        return tiles
    }

    /// About what a saved trail will take up. A mountain near a town has fuller
    /// tiles than these averages from New Hampshire, so say that it's a guess.
    public static func expectedBytes(for trail: Trail) -> Int {
        let ground = groundTiles(for: trail), deepest = ground.map(\.zoom).max()
        return tiles(for: trail).count * 2900 + ground.count * 122_000 + ground.count { $0.zoom == deepest } * 103_000
    }

    /// `onProgress` gets a share from 0 to 1.
    public func pack(
        _ trail: Trail, region: String, units: RunFormat.Units, into shelf: TrailShelf,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> SavedTrail {
        let tiles = try await map.tiles(Self.tiles(for: trail)) { done, all in
            onProgress(all > 0 ? 0.5 * Double(done) / Double(all) : 0.5)
        }
        // The trail isn't in this region's map.
        guard !tiles.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        var files = [TrailShelf.map: try TileArchive.file(tiles, kind: .vector, compression: .gzip)]
        let ground = try await ground(around: trail) { onProgress(0.5 + 0.4 * $0) }
        if !ground.isEmpty {
            files[TrailShelf.heights] = try TileArchive.file(ground, kind: .png, compression: .none)
            let deepest = Self.groundTiles(for: trail).map(\.zoom).max() ?? Self.ground.zooms.upperBound
            let grids = ground.filter { $0.key.zoom == deepest }.compactMapValues { read($0).flatMap(Contours.Ground.init) }
            // Coarser ground gets lines further apart, or a slope would be all lines.
            files[TrailShelf.contours] = try Contours(units, times: 1 << (Self.ground.zooms.upperBound - deepest)).geoJSON(grids)
        }
        try Task.checkCancellation()
        let saved = try shelf.add(trail, region: region, files: files)
        onProgress(1)
        return saved
    }

    private func ground(around trail: Trail, onProgress: (Double) -> Void) async throws -> [MapTile: Data] {
        let wanted = Self.groundTiles(for: trail).sorted { $0.number < $1.number }
        var found: [MapTile: Data] = [:], done = 0, bytes = 0
        try await withThrowingTaskGroup(of: (MapTile, Data?).self) { group in
            var waiting = wanted.makeIterator()
            func addNext() {
                guard let tile = waiting.next() else { return }
                group.addTask { (tile, try await heights(tile)) }
            }
            // A few at a time, to be kind to a free server.
            for _ in 0..<4 { addNext() }
            while let (tile, data) = try await group.next() {
                found[tile] = data
                bytes += data?.count ?? 0
                // The longest trails need about half of it.
                guard bytes <= 100 << 20 else { throw TileArchive.Problem.tooLarge }
                done += 1
                onProgress(Double(done) / Double(wanted.count))
                addNext()
            }
        }
        return found
    }
}
