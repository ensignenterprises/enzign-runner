import Foundation
import Testing
@testable import RunnerCore

private func place(_ latitude: Double, _ longitude: Double) -> RouteTrack.Place {
    RouteTrack.Place(latitude: latitude, longitude: longitude, distance: 0, time: 0)
}

/// Heads north from a point `east` kilometers away from the others.
private func trail(
    _ name: String, area: String? = nil, east: Double, kilometers: Double = 2, climb: Double? = 100, level: Trail.Level? = .easy
) -> Trail {
    let start = place(44, -71 + east / 80)
    return Trail(
        id: name, name: name, area: area, isLoop: false, climb: climb, descent: 0, level: level,
        line: [start, place(44 + kilometers / 111.195, start.longitude)]
    )
}

@Suite struct TrailListTests {
    private let list = TrailList(region: "us/x", name: "X", trails: [
        trail("Blue Trail", area: "North Woods", east: 9), trail("Blue Trail Extension", east: 1),
        trail("Mount Example Path", area: "Bluewater Park", east: 3, kilometers: 8, climb: 700, level: .hard),
        trail("Señora’s Way", east: 5, climb: nil, level: nil),
    ])

    private func names(_ text: String = "", near: (Double, Double)? = nil, _ change: (inout TrailFilter) -> Void = { _ in }) -> [String] {
        var filter = TrailFilter()
        filter.text = text
        change(&filter)
        return list.search(filter, near: near.map { (latitude: $0.0, longitude: $0.1) }).map(\.trail.name)
    }

    @Test func theClosestComeFirst() throws {
        #expect(names(near: (44, -71)) == ["Blue Trail Extension", "Mount Example Path", "Señora’s Way", "Blue Trail"])
        // Halfway along a trail is close to it, too.
        let found = try #require(list.search(near: (latitude: 44.03, longitude: -71 + 3.0 / 80)).first)
        #expect(found.trail.name == "Mount Example Path")
        #expect(try #require(found.away) < 5)
        #expect(list.search(near: (latitude: 44, longitude: -71), limit: 2).count == 2)
        #expect(list.search().allSatisfy { $0.away == nil })
    }

    @Test func findsTrailsByNameAndPark() {
        // The name itself wins over what is closer.
        #expect(names("blue trail", near: (44, -71)) == ["Blue Trail", "Blue Trail Extension"])
        #expect(names("blue", near: (44, -71)) == ["Blue Trail Extension", "Blue Trail", "Mount Example Path"])
        #expect(names("mt. example") == ["Mount Example Path"])
        #expect(names("senoras") == ["Señora’s Way"])
        #expect(names("woods BLUE") == ["Blue Trail"])
        // Only from the start of a word.
        #expect(names("rail").isEmpty)
    }

    @Test func filtersCombine() {
        #expect(names { $0.levels = [.hard] } == ["Mount Example Path"])
        #expect(names { $0.lengths = [.medium]; $0.climbs = [.much] } == ["Mount Example Path"])
        #expect(names { $0.lengths = [.short]; $0.climbs = [.much] }.isEmpty)
        // One whose climb isn't known shows up only when nobody asked.
        #expect(!names { $0.climbs = Set(TrailFilter.Climb.allCases) }.contains("Señora’s Way"))
        #expect(names { $0.lengths = Set(TrailFilter.Length.allCases) }.count == 4)
    }

    @Test func aTapFindsTheClosestTrail() {
        let all = list.search()
        #expect(TrailList.nearest(latitude: 44.01, longitude: -71 + 1.02 / 80, within: 100, among: all)?.trail.name == "Blue Trail Extension")
        #expect(TrailList.nearest(latitude: 44.01, longitude: -71 + 2.0 / 80, within: 100, among: all) == nil)
    }

    @Test func readsTheFileOfTheTool() throws {
        let line = Polyline.packed([place(44, -71), place(44.005, -71), place(44.01, -71.0025)])
        let file = """
        {"version":1,"region":"us/x","name":"X","trails":[{"id":"w5","name":"Ridge","where":null,"meters":1200,"loop":true,
        "up":310,"down":311,"heights":[1,2],"level":2,"line":"\(line)","sides":["\(line)"]},
        {"id":"w6","name":"Unknown","where":"Park","meters":1150,"loop":false,"line":"\(line)","new":"field"}]}
        """
        let trails = try TrailList(data: Data(file.utf8)).trails
        #expect(trails.map(\.id) == ["w5", "w6"])
        #expect(trails[0].level == .moderate && trails[0].isLoop && trails[0].climb == 310)
        // The example from Google's documentation.
        let example = Polyline.places("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        #expect(example.map(\.latitude) == [38.5, 40.7, 43.252])
        #expect(example.map(\.longitude) == [-120.2, -120.95, -126.453])
        #expect(trails[0].sidePlaces.count == 1)
        #expect(trails[1].climb == nil && trails[1].level == nil && trails[1].heights.isEmpty)
        #expect(throws: (any Error).self) { try TrailList(data: Data(file.replacingOccurrences(of: #""version":1"#, with: #""version":2"#).utf8)) }
    }

    @Test func leavesOutDamagedTrails() throws {
        let good = Polyline.packed([place(44, -71), place(44.01, -71)])
        // Says 1 km, and crosses the world again and again.
        let wild = Polyline.packed((0..<200).map { place($0 % 2 == 0 ? 60 : -60, $0 % 2 == 0 ? 170 : -10) })
        func list(_ key: String, _ value: String) throws -> TrailList {
            var fields = ["id": #""w1""#, "name": #""T""#, "meters": "1100", "loop": "false", "up": "5", "heights": "[1,2]", "line": "\"\(good)\""]
            fields[key] = value
            let text = fields.map { "\"\($0)\":\($1)" }.joined(separator: ",")
            return try TrailList(data: Data(#"{"version":1,"region":"us/x","name":"X","trails":[{\#(text)}]}"#.utf8))
        }
        #expect(try list("name", #""Fine""#).trails.count == 1)
        for (key, value) in [
            ("line", #""""#), ("line", #""!!!""#), ("line", "\"\(good.prefix(8))\""), ("line", "\"\(wild)\""), ("sides", "[\"\(wild)\"]"),
            // Millions of times the same place, which is short to write.
            ("line", "\"\(good)\(String(repeating: "?", count: 4_000_000))\""), ("sides", "[\"\(String(repeating: "?", count: 4_000_000))\"]"),
            ("meters", "1e300"), ("meters", "-5"), ("meters", "900000"), ("up", "1e300"), ("up", "-3"), ("heights", "[1,1e300]"), ("name", #""""#),
        ] {
            #expect(throws: (any Error).self, "\(key): \(value.prefix(20))") { try list(key, value) }
        }
        // Many trails that are each just short enough.
        let long = good + String(repeating: "?", count: 99_000)
        let many = (0..<80).map { #"{"id":"w\#($0)","name":"T","meters":1100,"loop":false,"line":"\#(long)"}"# }.joined(separator: ",")
        #expect(throws: (any Error).self) { try TrailList(data: Data(#"{"version":1,"region":"us/x","name":"X","trails":[\#(many)]}"#.utf8)) }
        // Even if one got through, it can be written as text.
        #expect(RunFormat(units: .miles).height(.infinity) == "0 ft")
        #expect(RunFormat(units: .miles).height(1e300).hasSuffix(" ft"))
    }

    @Test func takesInTrailsAcrossAState() throws {
        // Over 1,000 km and in 20,000 pieces, as the Continental Divide Trail in Colorado.
        let line = (0...20_000).map { place(31 + Double($0) * 0.00045, $0 % 2 == 0 ? -106 : -106.0002) }
        let trail = Trail(id: "w1", name: "Long Trail", area: nil, isLoop: false, line: line)
        #expect(trail.distance > 1_000_000 && trail.isSound)
        let file = try JSONEncoder().encode(trail), text = String(decoding: file, as: UTF8.self)
        let list = try TrailList(data: Data(#"{"version":1,"region":"us/x","name":"X","trails":[\#(text)]}"#.utf8))
        #expect(list.trails.map(\.name) == ["Long Trail"])
        // A long arm belongs to it, and a path hundreds of kilometers before its start doesn't.
        func with(_ side: [RouteTrack.Place]) throws -> Trail {
            var fields = try #require(try JSONSerialization.jsonObject(with: file) as? [String: Any])
            fields["sides"] = [Polyline.packed(side)]
            return try JSONDecoder().decode(Trail.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        #expect(try with([place(38, -106), place(38, -107.5)]).isSound)
        #expect(try !with([place(22, -106), place(22.01, -106)]).isSound)
    }

    @Test func linesSurviveTheirTextFormat() {
        let line = [place(44.26001, -71.25), place(44.27, -71.28006), place(-0.00001, 179.99999)]
        let back = Polyline.places(Polyline.packed(line))
        #expect(zip(line, back).allSatisfy { abs($0.latitude - $1.latitude) < 1e-6 && abs($0.longitude - $1.longitude) < 1e-6 })
        #expect(back.count == 3)
        // Damage ends the line instead of crashing.
        #expect(Polyline.places("\u{1}\u{2}").isEmpty)
        #expect(Polyline.places(String(repeating: "~", count: 100)).isEmpty)
    }

    @Test func thePhoneFindsItsRegion() throws {
        let square = Polyline.packed([place(42, -73), place(42, -71), place(45, -71), place(45, -73), place(42, -73)])
        let file = """
        {"version":1,"regions":[{"id":"us/x","name":"X","count":3,"trails":{"name":"x-1.trails.json.gz","bytes":10},
        "map":{"name":"x-1.pmtiles","bytes":20},"outline":["\(square)"]}]}
        """
        let catalog = try TrailCatalog(data: Data(file.utf8))
        #expect(catalog.region(latitude: 44, longitude: -72)?.id == "us/x")
        #expect(catalog.region(latitude: 44, longitude: -70) == nil)
        #expect(catalog.region("us/x")?.map.bytes == 20)
    }

    @Test func trailsAreShownAsEstimates() {
        let miles = RunFormat(units: .miles), kilometers = RunFormat(units: .kilometers)
        #expect(miles.trailDistance(5925) == "~3.7 mi")
        #expect(miles.trailClimb(1265) == "~4,150 ft")
        #expect(kilometers.trailClimb(1263) == "~1,265 m")
        #expect(kilometers.trailTime(11_856) == "~3:20")
        #expect(kilometers.trailTime(10) == "~0:05")
        #expect(miles.size(683_953) == "0.7 MB" && miles.size(104_679_422) == "105 MB")
        let trail = trail("Ridge", east: 0, kilometers: 5, climb: 600)
        #expect(abs(trail.walkingTime - 7200) < 5)
        #expect(kilometers.spokenTrail(trail) == "about 5.0 kilometers one way, 600 m of climb, 2 hours")
    }
}
