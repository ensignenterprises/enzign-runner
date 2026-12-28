import Foundation
import Testing
@testable import RunnerCore

/// Meters east and north of a made-up trailhead.
private typealias Corner = (east: Double, north: Double)

private let squeeze = cos(44 * Double.pi / 180)

private func place(_ corner: Corner) -> RouteTrack.Place {
    RouteTrack.Place(latitude: 44 + corner.north / 111_195, longitude: -71 + corner.east / (111_195 * squeeze), distance: 0, time: 0)
}

/// Writes vector tiles the way a map does: cut at the edges, with a little of
/// what is beyond them.
private struct MapMaker {
    struct Way {
        var corners: [Corner]
        var tags = ["kind": "path", "kind_detail": "footway"]
    }

    static func tiles(_ ways: [Way]) -> [MapTile: Data] {
        let zoom = PathNetwork.zoom, world = Double(1 << zoom)
        var tiles: [MapTile: [(Way, [(Int, Int)])]] = [:]
        for way in ways {
            let line = way.corners.map(place).map { MapTile.position(latitude: $0.latitude, longitude: $0.longitude) }
            let columns = line.map { Int($0.x * world) }, rows = line.map { Int($0.y * world) }
            for x in columns.min()!...columns.max()! {
                for y in rows.min()!...rows.max()! {
                    let points = line.map { (x: ($0.x * world - Double(x)) * 4096, y: ($0.y * world - Double(y)) * 4096) }
                    for part in cut(points) { tiles[MapTile(zoom: zoom, x: x, y: y), default: []].append((way, part)) }
                }
            }
        }
        return tiles.mapValues { layer($0) }
    }

    /// The parts of a line within a tile and 64 more on each side.
    private static func cut(_ line: [(x: Double, y: Double)]) -> [[(Int, Int)]] {
        var parts: [[(Int, Int)]] = []
        for (a, b) in zip(line, line.dropFirst()) {
            var low = 0.0, high = 1.0
            for (change, room) in [(a.x - b.x, a.x + 64), (b.x - a.x, 4160 - a.x), (a.y - b.y, a.y + 64), (b.y - a.y, 4160 - a.y)] {
                if change < 0 { low = max(low, room / change) } else if change > 0 { high = min(high, room / change) } else if room < 0 { high = -1 }
            }
            guard low < high else { continue }
            func at(_ share: Double) -> (Int, Int) { (Int((a.x + (b.x - a.x) * share).rounded()), Int((a.y + (b.y - a.y) * share).rounded())) }
            if low == 0, let last = parts.last?.last, last == at(0) { parts[parts.count - 1].append(at(high)) } else { parts.append([at(low), at(high)]) }
        }
        return parts
    }

    private static func layer(_ ways: [(Way, [(Int, Int)])]) -> Data {
        var keys: [String] = [], values: [String] = [], features: [UInt8] = []
        func index(_ text: String, _ all: inout [String]) -> Int {
            if let known = all.firstIndex(of: text) { return known }
            all.append(text)
            return all.count - 1
        }
        for (way, points) in ways {
            let tags = way.tags.sorted { $0.key < $1.key }.flatMap { [index($0.key, &keys), index($0.value, &values)] }
            func step(_ value: Int) -> [UInt8] { number(value < 0 ? -2 * value - 1 : 2 * value) }
            var shape = number(1 | 1 << 3) + step(points[0].0) + step(points[0].1) + number(2 | (points.count - 1) << 3)
            for (a, b) in zip(points, points.dropFirst()) { shape += step(b.0 - a.0) + step(b.1 - a.1) }
            features += field(2, field(2, tags.flatMap(number)) + number(3 << 3) + number(2) + field(4, shape))
        }
        let words = values.flatMap { value in
            field(4, value == "true" ? number(7 << 3) + number(1) : field(1, Array(value.utf8)))
        }
        let layer = field(1, Array("roads".utf8)) + features + keys.flatMap { field(3, Array($0.utf8)) } + words + number(5 << 3) + number(4096)
        return Data(field(3, field(1, Array("water".utf8))) + field(3, layer))
    }

    private static func number(_ value: Int) -> [UInt8] {
        var value = value, bytes: [UInt8] = []
        while value >= 128 {
            bytes.append(UInt8(value & 127 | 128))
            value >>= 7
        }
        return bytes + [UInt8(value)]
    }

    private static func field(_ number: Int, _ bytes: [UInt8]) -> [UInt8] { self.number(number << 3 | 2) + self.number(bytes.count) + bytes }
}

private let road = ["kind": "minor_road", "kind_detail": "residential"]

@Suite struct HikeDrawingTests {
    /// A path up a ridge, one back along a creek, and a road to both. It is
    /// wide enough for several tiles.
    private static let ways: [MapMaker.Way] = [
        .init(corners: [(0, 0), (300, 900), (100, 2000), (500, 3000)]),
        .init(corners: [(500, 3000), (1200, 2400), (1300, 1000), (0, 0)]),
        // Ends in the middle of the ridge path, a meter short of it.
        .init(corners: [(-800, 450), (149, 450)]),
        .init(corners: [(-2000, -300), (0, 0)], tags: road),
        .init(corners: [(-2000, -300), (-2000, 800)]),
        // Crosses the creek path on a bridge, and has no other way to it.
        .init(corners: [(600, 1500), (2500, 1500)], tags: ["kind": "path", "is_bridge": "true"]),
        .init(corners: [(0, 0), (0, -900)], tags: ["kind": "path", "access": "private"]),
        .init(corners: [(0, 0), (900, -50)], tags: ["kind": "path", "kind_detail": "sidewalk"]),
    ]

    private let network: PathNetwork
    init() throws { network = try PathNetwork(MapMaker.tiles(Self.ways)) }

    private func draw(_ corners: [Corner], within meters: Double = HikeDraft.reach) -> (draft: HikeDraft, isDone: [Bool]) {
        var draft = HikeDraft(on: network), isDone: [Bool] = []
        for corner in corners.map(place) { isDone.append(draft.add(latitude: corner.latitude, longitude: corner.longitude, within: meters)) }
        return (draft, isDone)
    }

    private func length(_ corners: [Corner]) -> Double {
        zip(corners, corners.dropFirst()).reduce(0) { $0 + hypot($1.1.east - $1.0.east, $1.1.north - $1.0.north) }
    }

    private func near(_ value: Double?, _ other: Double, by share: Double = 0.01) -> Bool { value.map { abs($0 - other) < other * share } ?? false }

    @Test func goesAlongThePaths() throws {
        let ridge = Self.ways[0].corners
        let (draft, isDone) = draw([(10, -10), (480, 3010)])
        #expect(isDone == [true, true] && near(draft.line.last?.distance, length(ridge)))
        // Between the ends of a leg, too.
        let part = draw([(100, 300), (200, 1450)]).draft
        #expect(near(part.line.last?.distance, length([(100, 300), (300, 900), (200, 1450)]), by: 0.03))
    }

    @Test func drawsALoopAndTakesItBack() throws {
        var (draft, _) = draw([(0, 0), (500, 3000), (1300, 1000), (0, 0)])
        let loop = try #require(draft.trail(id: "own/1", name: "Loop"))
        #expect(loop.isLoop && near(loop.distance, length(Self.ways[0].corners) + length(Self.ways[1].corners)))
        #expect(draft.stops.count == 4)
        draft.undo()
        #expect(draft.stops.count == 3 && draft.trail(id: "own/1", name: "Loop")?.isLoop == false)
        for _ in 0..<3 { draft.undo() }
        #expect(draft.isEmpty && draft.trail(id: "own/1", name: "Loop") == nil)
        draft.undo()
        #expect(draft.isEmpty)
    }

    @Test func pathsMeetWhereTheMapSaysSo() {
        // The side path ends just short of the ridge.
        #expect(near(draw([(-800, 450), (300, 900)]).draft.line.last?.distance, 950 + hypot(150, 450)))
        // Nobody can step off a bridge.
        #expect(draw([(2500, 1500), (1300, 1000)]).isDone == [true, false])
        // A road leads from one path to another, but a hike doesn't begin on it.
        #expect(near(draw([(-2000, 800), (300, 900)]).draft.line.last?.distance, 1100 + hypot(2000, 300) + hypot(300, 900)))
        #expect(draw([(-1000, -150)]).isDone == [false])
    }

    @Test func staysOffWhatIsNotAPath() {
        #expect(draw([(-500, 2000), (0, -900), (850, -50)]).isDone == [false, false, false])
        // Nothing far away counts, whatever the zoom of the map.
        #expect(draw([(-90, -90)], within: 5000).isDone == [false])
        #expect(HikeDraft(on: network).trail(id: "own/1", name: "Nothing") == nil)
    }

    @Test func refusesDamagedTiles() throws {
        let tiles = MapMaker.tiles(Self.ways)
        for (tile, data) in tiles {
            for length in stride(from: 0, to: data.count, by: 3) { _ = try? PathNetwork([tile: data.prefix(length)]) }
            for index in data.indices {
                var changed = data
                changed[index] ^= 0xFF
                _ = try? PathNetwork([tile: changed])
            }
        }
        #expect(try PathNetwork([:]).isEmpty)
    }

    // MARK: From a recording

    /// A place every 8 m, with GPS that drifts.
    private func recorded(_ corners: [Corner], seed: UInt64 = 1) -> [RouteTrack.Place] {
        var random = SeededRandom(seed: seed), off: Corner = (0, 0), walked: [RouteTrack.Place] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            let steps = max(1, Int(hypot(b.east - a.east, b.north - a.north) / 8))
            for step in 0..<steps {
                off = (off.east * 0.95 + random.next(within: 4), off.north * 0.95 + random.next(within: 4))
                let share = Double(step) / Double(steps)
                walked.append(place((a.east + (b.east - a.east) * share + off.east, a.north + (b.north - a.north) * share + off.north)))
            }
        }
        return walked
    }

    @Test func followsARecordingAlongThePaths() throws {
        let loop = Self.ways[0].corners + Self.ways[1].corners.dropFirst()
        for seed in UInt64(1)...4 {
            var draft = HikeDraft(on: network)
            let missing = draft.follow([recorded(loop, seed: seed)])
            #expect(missing.isEmpty)
            let trail = try #require(draft.trail(id: "own/1", name: "Loop"))
            #expect(trail.isLoop && near(trail.distance, length(loop), by: 0.02))
            // As if drawn by hand, so that each step can be taken back.
            #expect((3...8).contains(draft.stops.count))
        }
    }

    /// Nobody should be able to see from a shared hike where someone lives.
    @Test func leavesOutTheWayFromHome() throws {
        let home: [Corner] = [(-700, -900), (-400, -500), (-60, -60)], ridge = Self.ways[0].corners
        var draft = HikeDraft(on: network)
        let missing = draft.follow([recorded(home + ridge)])
        let door = place(home[0])
        #expect(missing.count == 1 && missing[0].meters(toLatitude: door.latitude, longitude: door.longitude) < 60)
        let first = try #require(draft.line.first)
        #expect(first.meters(toLatitude: 44, longitude: -71) < 45 && near(draft.line.last?.distance, length(ridge), by: 0.03))
    }

    @Test func keepsTheLongestPartWhenNoPathJoinsThem() {
        var draft = HikeDraft(on: network)
        // Off the bridge path, across open land, and then up the whole ridge.
        let missing = draft.follow([recorded([(2500, 1500), (2000, 1500)]), recorded([(2000, 300), (900, -600), (0, 0)] + Self.ways[0].corners)])
        #expect(near(draft.line.last?.distance, length(Self.ways[0].corners), by: 0.04) && !missing.isEmpty)
        #expect(HikeDraft(on: network).stops.isEmpty)
        var empty = HikeDraft(on: network)
        let nothing = empty.follow([]), wild = empty.follow([recorded([(-3000, 3000), (-3000, 5000)])])
        #expect(nothing.isEmpty && wild.count == 1 && empty.isEmpty)
    }

    // MARK: The board

    @Test func drawsOnASavedMap() async throws {
        let board = Trail.board(aroundLatitude: 44, longitude: -71)
        #expect(TrailPacker.tiles(for: board).isSuperset(of: MapMaker.tiles(Self.ways).keys))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shelf = TrailShelf(folder: folder), map = try TileArchive.file(MapMaker.tiles(Self.ways), kind: .vector, compression: .none)
        let saved = try shelf.add(board, region: "us/x", files: [TrailShelf.map: map])
        var draft = try await saved.draft { _ in nil }
        let isDone = draft.add(latitude: 44, longitude: -71)
        #expect(isDone && board.id != Trail.board(aroundLatitude: 44, longitude: -71).id)
        // Goes on somewhere else without losing the first area.
        let wider = board.board(withLatitude: 44.1, longitude: -71)
        #expect(TrailPacker.tiles(for: wider).isSuperset(of: TrailPacker.tiles(for: board)))
        shelf.clear()
        #expect(shelf.saved().isEmpty)
    }

    // MARK: Heights

    @Test func measuresTheClimb() throws {
        // 100 m higher for every kilometer north.
        let zoom = 13, side = Contours.Ground.side
        var tiles: [MapTile: Contours.Ground] = [:]
        for tile in MapTile.around([Self.ways[0].corners.map(place)], zooms: zoom...zoom, margin: 500) {
            tiles[tile] = Contours.Ground { _, row in
                let y = (Double(tile.y) + (Double(row) + 0.5) / Double(side)) / Double(1 << zoom)
                return Float(500 + (MapTile.place(x: 0, y: y).latitude - 44) * 111_195 / 10)
            }
        }
        let ground = GroundHeights(tiles, zoom: zoom)
        #expect(abs(try #require(ground.height(latitude: 44 + 1000 / 111_195, longitude: -71)) - 600) < 0.5)
        #expect(ground.height(latitude: 45, longitude: -71) == nil)
        var draft = HikeDraft(on: network, ground: ground)
        for corner in [(0, 0), (500, 3000)].map(place) {
            let isDone = draft.add(latitude: corner.latitude, longitude: corner.longitude)
            #expect(isDone)
        }
        let ridge = try #require(draft.trail(id: "own/1", name: "Ridge", notes: "Steep."))
        #expect(near(ridge.climb, 300, by: 0.02) && ridge.descent == 0 && ridge.heights.count == 64 && ridge.notes == "Steep.")
        #expect(ridge.level == .moderate && ridge.isSound)
    }
}

extension [String: Any] {
    fileprivate func part(_ name: String) -> [String: Any] { self[name] as? [String: Any] ?? [:] }
}

@Suite struct HikeSharingTests {
    private func trail(_ name: String = "Eagle Peak Loop", notes: String? = "Park at the station.", points: Int = 40) -> Trail {
        let line = (0..<points).map { place((Double($0) * 60, 300 * sin(Double($0) * 0.9))) }
        return Trail(
            id: "own/1", name: name, area: "Eagle Park", isLoop: false, climb: 320, descent: 12, level: .moderate, heights: [500, 700, 820],
            notes: notes, line: line
        )
    }

    @Test func aFriendGetsTheSameHike() throws {
        let hike = trail(), data = try HikeFile.data(hike), back = try HikeFile.trail(data, id: "own/2")
        #expect(back.name == hike.name && back.notes == hike.notes && back.climb == 320 && back.level == .moderate && back.heights == hike.heights)
        #expect(back.places.map(\.latitude) == hike.places.map(\.latitude) && back.id == "own/2" && back.area == nil)
        // Only what was drawn, and no trace of the phone it came from.
        let file = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(file.keys) == ["type", "properties", "geometry"])
        #expect(Set(file.part("properties").keys) == ["name", "notes", "climb", "descent", "level", "heights"])
        #expect(!String(decoding: data, as: UTF8.self).contains("own/"))
    }

    @Test(arguments: [
        "", "{}", "[]", #"{"type":"Feature","properties":{"name":"A"},"geometry":{"type":"Point","coordinates":[1,2]}}"#,
        #"{"type":"Feature","properties":{"name":" "},"geometry":{"type":"LineString","coordinates":[[-71,44],[-71,44.01]]}}"#,
        #"{"type":"Feature","properties":{"name":"Far"},"geometry":{"type":"LineString","coordinates":[[-71,44],[20,-60]]}}"#,
        #"{"type":"Feature","properties":{"name":"Off"},"geometry":{"type":"LineString","coordinates":[[-271,44],[-71,44.01]]}}"#,
        #"{"type":"Feature","properties":{"name":"Short"},"geometry":{"type":"LineString","coordinates":[[-71],[-71]]}}"#,
        #"{"type":"Feature","properties":{"name":"Deep","climb":-5},"geometry":{"type":"LineString","coordinates":[[-71,44],[-71,44.01]]}}"#,
    ]) func refusesWhatIsNoHike(text: String) {
        #expect(throws: (any Error).self) { try HikeFile.trail(Data(text.utf8), id: "own/2") }
    }

    @Test func shortensWhatIsTooLong() throws {
        let long = trail(String(repeating: "a", count: 300), notes: "One\u{0}\nTwo\u{7} " + String(repeating: "b", count: 900))
        let back = try HikeFile.trail(HikeFile.data(long), id: "own/2")
        #expect(back.name.count == 80 && back.notes?.count == 500 && back.notes?.hasPrefix("One\nTwo b") == true)
        #expect(throws: (any Error).self) { try HikeFile.trail(Data(count: HikeFile.largest + 1), id: "own/2") }
    }

    @Test func fillsInGitHubsPage() throws {
        let page = try HikeFile.page(for: trail("Señor's Peak & Creek"), region: "us/new-hampshire", repository: "a/b")
        let parts = try #require(URLComponents(url: page, resolvingAgainstBaseURL: false))
        #expect(parts.host == "github.com" && parts.path == "/a/b/new/main/trails/us/new-hampshire")
        let items = Dictionary(uniqueKeysWithValues: try #require(parts.queryItems).map { ($0.name, $0.value ?? "") })
        #expect(items["filename"] == "senors-peak-creek.geojson")
        let value = try #require(items["value"])
        let file = try #require(JSONSerialization.jsonObject(with: Data(value.utf8)) as? [String: Any])
        // tools/trails/hikes.py refuses anything more than this.
        #expect(Set(file.part("properties").keys) == ["name", "notes"])
        #expect(Set(file.part("geometry").keys) == ["type", "coordinates"])
        // A plus would arrive as a space.
        #expect(try !HikeFile.page(for: trail("One + Two"), region: "us/x", repository: "a/b").absoluteString.contains("+"))
    }

    @Test func aLongHikeStillFitsInAnAddress() throws {
        let page = try HikeFile.page(for: trail(notes: String(repeating: "Ü", count: 500), points: 1500), region: "us/x", repository: "a/b")
        #expect(page.absoluteString.utf8.count < 8000)
    }

    @Test func refusesWhatTheToolWould() {
        #expect(throws: HikeFile.Refusal.link) { try HikeFile.page(for: trail(notes: "See https://example.com"), region: "us/x", repository: "a/b") }
        #expect(throws: HikeFile.Refusal.link) { try HikeFile.page(for: trail(notes: "Ask me@example.com"), region: "us/x", repository: "a/b") }
        #expect(throws: HikeFile.Refusal.name) { try HikeFile.page(for: trail("42"), region: "us/x", repository: "a/b") }
    }

    @Test func keepsOwnHikes() throws {
        let file = OwnHikesFile(url: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())/own.json"))
        var hikes = try file.load()
        hikes.keep(trail(), region: "us/x", isMine: true)
        hikes.markSent("own/1")
        try file.save(hikes)
        #expect(try file.load() == hikes && hikes.hike("own/1")?.isSent == true)
        // Changed after it was sent, so everyone has another hike.
        hikes.keep(trail("Eagle Peak"), region: "us/x", isMine: true)
        #expect(hikes.all.count == 1 && hikes.all[0].trail.name == "Eagle Peak" && !hikes.all[0].isSent)
        hikes.remove("own/1")
        #expect(hikes.all.isEmpty && OwnHikes.isOwn(OwnHikes.newID()) && !OwnHikes.isOwn("us/x/1"))
    }

    @Test func noticesWhenEveryoneHasIt() {
        let own = trail()
        func list(_ id: String, _ name: String, north: Double = 0) -> TrailList {
            let line = own.places.map { place in
                var place = place
                place.latitude += north / 111_195
                return place
            }
            return TrailList(region: "us/x", name: "X", trails: [Trail(id: id, name: name, area: nil, isLoop: false, line: line)])
        }
        #expect(OwnHikes.isListed(own, in: list("us/x/eagle", "Eagle Peak loop")))
        #expect(!OwnHikes.isListed(own, in: list("own/1", "Eagle Peak Loop")))
        #expect(!OwnHikes.isListed(own, in: list("us/x/eagle", "Eagle Peak Loop", north: 9000)))
        #expect(!OwnHikes.isListed(own, in: list("us/x/eagle", "Eagle Peak Loop Extension")))
    }
}
