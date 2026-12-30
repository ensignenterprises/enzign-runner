import Foundation
import Testing
@testable import RunnerCore

/// Hands out parts of a file from memory, and counts what was asked for.
private actor MemorySource: ByteSource {
    let data: Data
    private(set) var requests: [Range<Int>] = []

    init(_ data: Data) { self.data = data }

    func bytes(_ range: Range<Int>) async throws -> Data {
        requests.append(range)
        return Data(data[min(range.lowerBound, data.count)..<min(range.upperBound, data.count)])
    }
}

private func place(_ latitude: Double, _ longitude: Double) -> RouteTrack.Place {
    RouteTrack.Place(latitude: latitude, longitude: longitude, distance: 0, time: 0)
}

@Suite struct GzipTests {
    /// Made by zlib from the words below.
    private let packed = """
    H4sIAAAAAAACA21UW27DMAy7io8QP+9TNNlaLG2KrkWvP8QkFdvYTxy/KIqiPG+f++W6rsWdn8vyM7nf9+12fWV3W07z9klu5gHvntf5e5lsYXL37\
    XW+FFtI//wF4miM7nF6XTKwcp2k+mV8i1Kxg/taTy+PiXfvB+L2kMWt2/aItosxCEGHKy4AExc9YhbmrOXMubcssl2ooLmi4BuNhUbsDWKlSjI0iK\
    AZjZ90p6hQhvzq2qTZAO1NWu5DzgYn1OC5Kco+9yzFbA4QBaVf8QKZHupoZMEOP+BeaeLo6h5pMlzx1S7YYTciPfog8YwUb5wioZHKWLHCkIDev8V\
    qCBDiQx/GhCAI6RuRYv1P8iGl5Wy0+qSNPiodv5OeGJUCHnkQM5o52JO9i6xVe8cffUGQ/SxNk0wgjUhuDx3sPnkrjZ2kp8nxVYFxoQxvReiUC9ZV\
    vflyk03lpldgEKp3W+x6IFokcWUB5RY9Xige5cKkeQcOp0ZLhbboSin/jh2X+sdFmWoR8YgAA2EJBdc7Jd93qZThkbOispxsTfBiP6CkB0mVmgzGF\
    jEpunbPVly6HEIRQ3uwFheRDp9bnvgDJiHISlcGAAA=
    """

    private var words: Data {
        let words = ["uphill", "downhill", "flat", "ridge", "creek", "notch", "summit", "meadow", "loop", "path"]
        var number = 1
        return Data((0..<220).map { _ in
            number = number * 48271 % 2_147_483_647
            return "\(words[number % 10])\(number % 7)"
        }.joined(separator: " ").utf8)
    }

    @Test func unpacksEveryKindOfBlock() throws {
        #expect(try Gzip.unpacked(#require(Data(base64Encoded: packed))) == words)
        let fixed = try #require(Data(base64Encoded: "H4sIAAAAAAACAyspSszMUShBkADS06jUEQAAAA=="))
        #expect(try Gzip.unpacked(fixed) == Data("trail trail trail".utf8))
        let stored = try #require(Data(base64Encoded: "H4sIAAAAAAAEAwEFAPr/dHJhaWyPhWiyBQAAAA=="))
        #expect(try Gzip.unpacked(stored) == Data("trail".utf8))
    }

    @Test func refusesDamagedFiles() throws {
        let whole = try #require(Data(base64Encoded: packed))
        #expect(throws: (any Error).self) { try Gzip.unpacked(Data()) }
        #expect(throws: (any Error).self) { try Gzip.unpacked(whole, limit: 100) }
        // Every way of cutting it off, and every changed byte, ends in an error instead of a crash.
        for length in 0..<whole.count {
            #expect(throws: (any Error).self) { try Gzip.unpacked(whole.prefix(length)) }
        }
        for index in 10..<whole.count {
            var changed = whole
            changed[index] ^= 0x55
            #expect((try? Gzip.unpacked(changed)) == nil)
        }
    }
}

@Suite struct TileArchiveTests {
    /// The numbers of the first tiles in the PMTiles specification.
    @Test func numbersTilesAsTheFormatDoes() {
        #expect(MapTile(zoom: 0, x: 0, y: 0).number == 0)
        #expect(MapTile(zoom: 1, x: 0, y: 0).number == 1)
        #expect(MapTile(zoom: 1, x: 0, y: 1).number == 2)
        #expect(MapTile(zoom: 1, x: 1, y: 1).number == 3)
        #expect(MapTile(zoom: 1, x: 1, y: 0).number == 4)
        #expect(MapTile(zoom: 2, x: 0, y: 0).number == 5)
        #expect(MapTile(zoom: 12, x: 3423, y: 1763).number == 19_078_479)
        // No number twice, and none left out.
        let numbers = (0..<16).flatMap { x in (0..<16).map { MapTile(zoom: 4, x: x, y: $0).number } }
        #expect(numbers.sorted() == Array(85..<341))
    }

    private let tiles: [MapTile: Data] = {
        var tiles: [MapTile: Data] = [:]
        for index in 0..<40 {
            // Two in a row are the same, as at sea.
            let half = index / 2
            tiles[MapTile(zoom: 8, x: 70 + index % 8, y: 90 + index / 8)] = Data(repeating: UInt8(half), count: 100 + half)
        }
        return tiles
    }()

    @Test func readsBackWhatItWrote() async throws {
        let archive = TileArchive(MemorySource(try TileArchive.file(tiles, kind: .png, compression: .none)))
        #expect(try await archive.tiles(Set(tiles.keys)) == tiles)
        let some = Set(tiles.keys.filter { $0.x == 72 }), missing = MapTile(zoom: 8, x: 1, y: 1)
        #expect(try await archive.tiles(some.union([missing])) == tiles.filter { some.contains($0.key) })
    }

    @Test func downloadsOnlyWhatIsNeeded() async throws {
        let big = tiles.mapValues { _ in Data((0..<60_000).map { _ in UInt8.random(in: 0...255) }) }
        let source = MemorySource(try TileArchive.file(big, kind: .vector, compression: .gzip))
        let wanted = try #require(big.keys.first { $0.x == 75 })
        _ = try await TileArchive(source).tiles([wanted])
        #expect(await source.requests.count == 2)
        #expect(await source.requests.last?.count == 60_000)
    }

    @Test func joinsRangesThatAreClose() {
        #expect(TileArchive.merged([500..<600, 0..<100, 100..<200, 90..<150], gap: 50) == [0..<200, 500..<600])
        #expect(TileArchive.merged([0..<100, 150..<200], gap: 50) == [0..<200])
        #expect(TileArchive.merged([]).isEmpty)
    }

    @Test func refusesDamagedArchives() async throws {
        let whole = try TileArchive.file(tiles, kind: .png, compression: .none)
        for length in [0, 7, 126, 200] {
            let archive = TileArchive(MemorySource(whole.prefix(length)))
            await #expect(throws: (any Error).self) { try await archive.tiles(Set(tiles.keys)) }
        }
        // A changed byte in the header or the entries must never crash.
        for index in 0..<400 {
            var changed = whole
            changed[index] = 0xFF
            _ = try? await TileArchive(MemorySource(changed)).tiles(Set(tiles.keys))
        }
    }

    /// An archive with a root and one more level, as large ones have. The
    /// numbers are the entries' number, run, length and offset, all as written.
    private func layered(_ root: [[UInt64]], _ leaf: [[UInt64]], tiles: Int) throws -> MemorySource {
        func packed(_ entries: [[UInt64]]) -> Data {
            var bytes: [UInt8] = []
            func add(_ value: UInt64) {
                var value = value
                while value >= 0x80 {
                    bytes.append(UInt8(value & 0x7F) | 0x80)
                    value >>= 7
                }
                bytes.append(UInt8(value))
            }
            add(UInt64(entries.count))
            for column in 0..<4 { for entry in entries { add(entry[column]) } }
            return Data(bytes)
        }
        var file = try TileArchive.file([MapTile(zoom: 0, x: 0, y: 0): Data([1])], kind: .png, compression: .none).prefix(127)
        let (rootData, leafData) = (packed(root), packed(leaf))
        for (at, value) in [(8, 127), (16, rootData.count), (40, 127 + rootData.count), (48, leafData.count),
                            (56, 127 + rootData.count + leafData.count), (64, tiles)] {
            withUnsafeBytes(of: UInt64(value).littleEndian) { file.replaceSubrange(at..<at + 8, with: $0) }
        }
        return MemorySource(file + rootData + leafData + Data((0..<min(tiles, 1000)).map { UInt8($0 % 251) }))
    }

    private let first = (0..<4).map { MapTile(zoom: 1, x: [0, 0, 1, 1][$0], y: [0, 1, 1, 0][$0]) }

    @Test func followsEntriesThatPointToMore() async throws {
        // Tiles 1 and 2 are the same, 3 is right behind them, and 4 is missing.
        let source = try layered([[1, 0, 9, 1]], [[1, 2, 10, 1], [2, 1, 5, 0]], tiles: 15)
        let tiles = try await TileArchive(source).tiles(Set(first))
        #expect(tiles.mapValues { [UInt8]($0) } == [
            first[0]: Array(0..<10), first[1]: Array(0..<10), first[2]: Array(10..<15),
        ])
    }

    @Test func refusesNumbersThatDontFit() async throws {
        // Lengths that add up to more than a number holds.
        let large = UInt64(1) << 59
        let endless = [[1, 1, large, 1]] + (0..<40).map { _ in [1, 1, large, 0] }
        await #expect(throws: TileArchive.Problem.self) { try await TileArchive(layered(endless, [], tiles: 10)).tiles(Set(first)) }
        // One that points to itself.
        await #expect(throws: TileArchive.Problem.self) {
            try await TileArchive(layered([[1, 0, 5, 1]], [[1, 0, 5, 1]], tiles: 10)).tiles(Set(first))
        }
        // A directory that says it has more entries than any map.
        let many = [[UInt64]](repeating: [1, 1, 1, 1], count: 1_000_001)
        await #expect(throws: TileArchive.Problem.self) {
            try await TileArchive(layered([[1, 0, 4_000_004, 1]], many, tiles: 10)).tiles(Set(first))
        }
        // Few bytes in the file, but many in memory.
        let half = UInt64(40 << 20)
        await #expect(throws: TileArchive.Problem.self) {
            try await TileArchive(layered([[1, 4, half, 1]], [], tiles: 40 << 20)).tiles(Set(first))
        }
    }

    @Test func aShortTrailGetsARectangleAndALongOneAStrip() {
        let short = [place(44.26, -71.25), place(44.27, -71.28)]
        let box = MapTile.around([short], zooms: 14...14, margin: 1500)
        let columns = Set(box.map(\.x)), rows = Set(box.map(\.y))
        #expect(box.count == columns.count * rows.count)
        for end in short { #expect(box.contains(MapTile(zoom: 14, latitude: end.latitude, longitude: end.longitude))) }

        let long = [place(43.5, -72), place(44, -71.5)]
        let strip = MapTile.around([long], zooms: 14...14, margin: 1500)
        #expect(strip.count < Set(strip.map(\.x)).count * Set(strip.map(\.y)).count / 2)
        // Its two points are far apart, but nothing between them is left out.
        for step in 0...100 {
            let at = long[0].moved(Double(step) / 100, towards: long[1])
            #expect(strip.contains(MapTile(zoom: 14, latitude: at.latitude, longitude: at.longitude)))
        }
    }
}

@Suite struct ContourTests {
    private struct Shape: Decodable {
        struct Feature: Decodable {
            struct Properties: Decodable { let height: Int, bold: Bool }
            struct Geometry: Decodable { let coordinates: [[[Double]]] }
            let properties: Properties
            let geometry: Geometry
        }
        let features: [Feature]
    }

    private let tile = MapTile(zoom: 13, x: 2474, y: 2970)

    private func lines(_ tiles: [MapTile: Contours.Ground], _ units: RunFormat.Units = .kilometers) throws -> [Shape.Feature] {
        try JSONDecoder().decode(Shape.self, from: Contours(units).geoJSON(tiles)).features
    }

    @Test func aRoundHillHasRings() throws {
        // 100 m high in the middle, and a meter lower with each square.
        let hill = Contours.Ground { 100 - Float(hypot(Double($0) - 127.5, Double($1) - 127.5)) }
        let found = try lines([tile: hill]).filter { $0.properties.height > 0 }
        #expect(found.map(\.properties.height) == Array(stride(from: 10, through: 90, by: 10)))
        #expect(found.filter(\.properties.bold).map(\.properties.height) == [50])
        for feature in found {
            let ring = try #require(feature.geometry.coordinates.first)
            #expect(feature.geometry.coordinates.count == 1)
            #expect(ring.first == ring.last)
        }
    }

    @Test func usesFeetWithMiles() throws {
        let slope = Contours.Ground { column, _ in Float(column) * 0.3048 }
        #expect(try lines([tile: slope], .miles).map(\.properties.height) == [0, 40, 80, 120, 160, 200, 240])
        // Coarser ground, further apart.
        let far = try JSONDecoder().decode(Shape.self, from: Contours(.miles, times: 2).geoJSON([tile: slope])).features
        #expect(far.map(\.properties.height) == [0, 80, 160, 240])
    }

    @Test func linesMeetWhereTilesDo() throws {
        let next = MapTile(zoom: 13, x: tile.x + 1, y: tile.y)
        let slope = Contours.Ground { _, row in Float(row) / 4 }
        let found = try lines([tile: slope, next: slope]).filter { $0.properties.height == 30 }
        let ends = found.flatMap { $0.geometry.coordinates }.flatMap { [$0.first, $0.last] }.compactMap { $0 }.map { $0[0] }.sorted()
        #expect(ends.count == 4)
        #expect(abs(ends[1] - ends[2]) < 0.00002)
    }

    @Test func readsHeightsFromColors() throws {
        var colors = [UInt8](repeating: 0, count: 4 * 256 * 256)
        (colors[0], colors[1], colors[2]) = (135, 125, 128)
        let ground = try #require(Contours.Ground(rgba: colors))
        #expect(ground.heights[0] == 1917.5)
        #expect(Contours.Ground(rgba: [1, 2, 3]) == nil)
        // Damaged: up and down by thousands of meters with every square.
        #expect(try lines([tile: Contours.Ground { column, row in (column + row) % 2 == 0 ? 0 : 8000 }]).isEmpty)
        // Nothing there, which isn't a place 32 km below the sea.
        #expect(try lines([tile: Contours.Ground { _, _ in -32768 }]).isEmpty)
    }
}

@Suite struct TrailPackerTests {
    private let trail = Trail(
        id: "w1", name: "Made-up Trail", area: nil, isLoop: false, line: [place(44.26, -71.25), place(44.27, -71.28)]
    )
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var shelf: TrailShelf { TrailShelf(folder: folder) }

    private func region(without gone: MapTile? = nil) throws -> MemorySource {
        var tiles = Dictionary(uniqueKeysWithValues: TrailPacker.tiles(for: trail).map { ($0, Data("\($0)".utf8)) })
        if let gone { tiles[gone] = nil }
        return MemorySource(try TileArchive.file(tiles, kind: .vector, compression: .gzip))
    }

    private func packer(_ map: MemorySource, heights: @escaping TrailPacker.HeightSource) -> TrailPacker {
        TrailPacker(map: map, heights: heights) { _ in
            (0..<256 * 256).flatMap { [128, UInt8($0 / 256), 0, 255] }
        }
    }

    @Test func savesEverythingTheMapNeeds() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let saved = try await packer(try region()) { Data("\($0)".utf8) }.pack(trail, region: "us/x", units: .miles, into: shelf)
        #expect(shelf.saved() == [saved])
        #expect(saved.trail == trail)
        #expect(saved.bytes > 0)
        let wanted = TrailPacker.tiles(for: trail)
        let tiles = try await TileArchive(MemorySource(try Data(contentsOf: saved.map))).tiles(wanted)
        #expect(tiles.count == wanted.count)
        #expect(tiles.allSatisfy { $0.value == Data("\($0.key)".utf8) })
        #expect(try Data(contentsOf: #require(saved.contours)).count > 1000)

        // Again, such as after the map was updated: one copy, in a new place.
        let again = try await packer(try region()) { _ in nil }.pack(trail, region: "us/x", units: .miles, into: shelf)
        #expect(shelf.saved() == [again])
        #expect(again.folder != saved.folder)
        // Without heights there is still a map.
        #expect(again.heights == nil && again.contours == nil)

        try shelf.remove(again)
        #expect(shelf.saved().isEmpty)
    }

    @Test func aFailedDownloadLeavesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        await #expect(throws: URLError.self) {
            try await packer(try region()) { _ in throw URLError(.notConnectedToInternet) }
                .pack(trail, region: "us/x", units: .miles, into: shelf)
        }
        await #expect(throws: (any Error).self) {
            try await packer(MemorySource(Data("Not Found".utf8))) { _ in nil }.pack(trail, region: "us/x", units: .miles, into: shelf)
        }
        #expect(shelf.saved().isEmpty)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(".cut-off"), withIntermediateDirectories: true)
        shelf.tidy()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func theStyleUsesOnlyFilesOnThePhone() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        // The style the app ships.
        let file = URL(fileURLWithPath: #filePath).appendingPathComponent("../../../../App/Trails/TrailMap.json").standardized
        let template = try Data(contentsOf: file), fonts = URL(fileURLWithPath: "/fonts/")
        // What the app's themes have.
        let names = ["paper", "ink", "muted", "lineStrong", "route", "land", "woods", "water", "stream", "waterName", "light", "shadow"]
        let colors = Dictionary(uniqueKeysWithValues: names.map { ($0, "#123456") })
        func style(_ saved: SavedTrail) throws -> [String: Any] {
            let text = try TrailStyle.json(template, for: saved, fonts: fonts, colors: colors)
            #expect(text.contains("#123456") && !text.contains("@"))
            #expect(!text.contains("http"))
            return try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        }
        func sources(_ style: [String: Any]) throws -> Set<String> {
            let known = Set(try #require(style["sources"] as? [String: Any]).keys)
            let layers = try #require(style["layers"] as? [[String: Any]])
            #expect(layers.count > 10)
            #expect(Set(layers.compactMap { $0["source"] as? String }) == known)
            return known
        }
        let full = try await packer(try region()) { Data("\($0)".utf8) }.pack(trail, region: "us/x", units: .miles, into: shelf)
        let whole = try style(full)
        #expect(try sources(whole) == ["map", "heights", "contours", "trail"])
        #expect(whole["glyphs"] as? String == "file:///fonts/{fontstack}/{range}.pbf")
        let flat = try await packer(try region()) { _ in nil }.pack(trail, region: "us/x", units: .miles, into: shelf)
        #expect(try sources(style(flat)) == ["map", "trail"])
        #expect(throws: CocoaError.self) { try TrailStyle.json(template, for: full, fonts: fonts, colors: ["paper": "#123456"]) }
    }
}
