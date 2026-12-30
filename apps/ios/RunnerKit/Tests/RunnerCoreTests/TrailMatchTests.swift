import Foundation
import Testing
@testable import RunnerCore

/// Meters east and north of a made-up trailhead.
private typealias Corner = (east: Double, north: Double)

private func line(_ corners: [Corner]) -> [RouteTrack.Place] {
    corners.map {
        RouteTrack.Place(
            latitude: 44 + $0.north / 111_195, longitude: -71 + $0.east / (111_195 * cos(44 * Double.pi / 180)), distance: 0, time: 0
        )
    }
}

private func trail(_ name: String, _ corners: [Corner], isLoop: Bool = false) -> Trail {
    Trail(id: "us/x/\(name)", name: name, area: nil, isLoop: isLoop, climb: 100, descent: 0, level: .easy, line: line(corners))
}

@Suite struct TrailMatchTests {
    private static let ridge: [Corner] = [(0, 0), (300, 900), (100, 2000), (500, 3000)]
    private static let creek: [Corner] = [(500, 3000), (1200, 2400), (1300, 1000), (0, 0)]
    private let list = TrailList(region: "us/x", name: "X", trails: [
        trail("Ridge", ridge), trail("Creek", creek), trail("Ridge and Creek Loop", ridge + creek.dropFirst(), isLoop: true),
        trail("Spur", [(100, 2000), (-300, 2100)]), trail("Far away", ridge.map { ($0.east + 30_000, $0.north) }),
        // Exactly north, so its box has no width.
        trail("Fire Road", [(4000, 0), (4000, 3000)]),
    ])

    /// Walks along the corners with a place every 15 m, and GPS that drifts.
    private func hike(_ corners: [Corner], drift: Double = 12, seed: UInt64 = 1) -> [[RouteTrack.Place]] {
        var random = SeededRandom(seed: seed), off: Corner = (0, 0), walked: [Corner] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            let steps = max(1, Int(hypot(b.east - a.east, b.north - a.north) / 15))
            for step in 0..<steps {
                off = (off.east * 0.9 + random.next(within: drift * 0.7), off.north * 0.9 + random.next(within: drift * 0.7))
                let share = Double(step) / Double(steps)
                walked.append((a.east + (b.east - a.east) * share + off.east, a.north + (b.north - a.north) * share + off.north))
            }
        }
        return [line(walked)]
    }

    private func name(_ corners: [Corner], drift: Double = 12, seed: UInt64 = 1) -> String? {
        list.trail(along: hike(corners, drift: drift, seed: seed))?.name
    }

    @Test func knowsATrailAndALoopOverTwo() {
        let ridge = Self.ridge, creek = Self.creek
        for seed in UInt64(1)...5 {
            #expect(name(ridge + ridge.reversed().dropFirst(), seed: seed) == "Ridge")
            #expect(name(creek.reversed(), seed: seed) == "Creek")
            #expect(name(ridge + creek.dropFirst(), seed: seed) == "Ridge and Creek Loop")
            #expect(name([(4000, 0), (4000, 3000)], seed: seed) == "Fire Road")
        }
    }

    @Test func aHikeNeedNotReachTheEnd() {
        #expect(name([(0, 0), (300, 900), (200, 1450), (300, 900), (0, 0)]) == "Ridge")
        // The first few hundred meters say too little.
        #expect(name([(0, 0), (150, 450), (0, 0)]) == nil)
    }

    @Test func theWayThereCounts() {
        // From a parking lot 600 m away.
        let there: [Corner] = [(-600, 0)] + Self.ridge
        #expect(name(there + there.reversed().dropFirst()) == "Ridge")
        // Mostly somewhere else, and only past the trail.
        #expect(name([(-6000, 0)] + Self.ridge) == nil)
        #expect(name([(-2000, 1000), (3000, 1000)]) == nil)
    }

    @Test func aGapSplitsTheHike() {
        let whole = hike(Self.ridge)[0]
        #expect(list.trail(along: [Array(whole[..<80]), Array(whole[100...])])?.name == "Ridge")
        #expect(list.trail(along: []) == nil && list.trail(along: [[whole[0]]]) == nil)
        #expect(list.trail(along: [[whole[0], whole[0]]]) == nil)
        #expect(TrailList(region: "", name: "", trails: []).trail(along: [whole]) == nil)
    }
}

@Suite struct FavoriteTrailsTests {
    private let ridge = trail("Ridge", [(0, 0), (0, 2000)]), creek = trail("Creek", [(0, 0), (2000, 0)])

    private func file() -> FavoriteTrailsFile {
        FavoriteTrailsFile(url: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID())/favorites.json"))
    }

    @Test func theNewestComesFirstAndASecondTapTakesItOut() {
        var favorites = FavoriteTrails()
        favorites.toggle(ridge, region: "us/x")
        favorites.toggle(creek, region: "us/x")
        #expect(favorites.all.map(\.trail.name) == ["Creek", "Ridge"] && favorites.contains(ridge.id))
        favorites.toggle(ridge, region: "us/x")
        #expect(favorites.all.map(\.trail.name) == ["Creek"] && !favorites.contains(ridge.id))
    }

    @Test func savesAndLoads() throws {
        let file = file()
        #expect(try file.load() == FavoriteTrails())
        var favorites = FavoriteTrails()
        favorites.toggle(ridge, region: "us/x")
        try file.save(favorites)
        #expect(try file.load() == favorites)
        #expect(try file.load().all[0].trail.places == ridge.places)
        // A damaged file is put aside instead of being lost.
        try Data("{".utf8).write(to: file.url)
        #expect(try file.load() == FavoriteTrails())
        #expect(FileManager.default.fileExists(atPath: file.url.appendingPathExtension("damaged").path))
    }

    @Test func takesOverANewerList() {
        var favorites = FavoriteTrails()
        favorites.toggle(ridge, region: "us/x")
        let longer = trail("Ridge", [(0, 0), (0, 3000)])
        favorites.update(from: TrailList(region: "us/x", name: "X", trails: [longer, creek]))
        #expect(favorites.all.map(\.trail) == [longer] && favorites.all[0].region == "us/x")
        // One that the list doesn't have anymore stays.
        favorites.update(from: TrailList(region: "us/x", name: "X", trails: [creek]))
        #expect(favorites.all.map(\.trail) == [longer])
    }

    @Test func aListTakesInTrailsFromElsewhere() {
        let list = TrailList(region: "us/x", name: "X", trails: [ridge])
        let more = list.adding([creek, ridge, creek])
        #expect(more.trails == [ridge, creek] && more.trail(creek.id) == creek)
        var filter = TrailFilter()
        filter.text = "cre"
        #expect(more.search(filter).map(\.trail) == [creek])
    }

    @Test func guessesTheSizeOfADownload() {
        let short = TrailPacker.expectedBytes(for: ridge), long = TrailPacker.expectedBytes(for: trail("Long", [(0, 0), (20_000, 30_000)]))
        #expect((1_000_000...3_000_000).contains(short) && (7_000_000...20_000_000).contains(long))
        // A trail across a state gets coarser ground instead of a download that can't be saved.
        let state = trail("State", (0...1000).map { (east: Double($0 % 2) * 400, north: Double($0) * 1000) })
        let zooms = Set(TrailPacker.groundTiles(for: state).map(\.zoom))
        #expect(zooms.contains(10) && !zooms.contains(13) && TrailPacker.groundTiles(for: state).count < 600)
        #expect((20_000_000...100_000_000).contains(TrailPacker.expectedBytes(for: state)))
        // Also its map, when it goes east. A tile near a town has 13 KB, and an archive can have 60 MB.
        let east = trail("East", (0...1175).map { (east: Double($0) * 1000, north: Double($0 % 2) * 400) })
        let tiles = TrailPacker.tiles(for: east)
        #expect(tiles.count <= 4000 && Set(tiles.map(\.zoom)).isSuperset(of: 9...14))
        #expect(TrailPacker.tiles(for: ridge).contains { $0.zoom == 15 })
        #expect(RunFormat(units: .miles).expectedSize(2_960_000) == "~3 MB" && RunFormat(units: .miles).expectedSize(40_000) == "~1 MB")
    }

    @Test func hasAnOutline() throws {
        let outline = try #require(trail("Loop", [(0, 0), (1000, 0), (1000, 1000), (0, 0)], isLoop: true).outline)
        #expect(outline.lines.count == 1 && outline.lines[0].count == 4)
    }
}
