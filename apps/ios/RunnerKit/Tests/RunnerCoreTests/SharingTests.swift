import Testing
@testable import RunnerCore

@Suite struct ShareTextTests {
    private let recording = SyntheticRun(legs: [
        .init(meters: 1609.344, grade: 0, speed: 3, bpm: 150),
        .init(meters: 1609.344, grade: 0.04, speed: 2.5, bpm: 165),
        .init(meters: 804.672, grade: 0, speed: 3, bpm: 150),
    ]).recording()

    @Test func listsTheRunTheWeatherAndEachPart() {
        let text = ShareText.make(
            for: RunAnalysis(recording),
            weather: Weather(temperature: 20, humidity: 59),
            format: RunFormat(units: .miles)
        )
        #expect(text.hasPrefix("I ran 2.50 mi in 24:08\n"))
        #expect(text.contains("68°F, 59% humidity"))
        #expect(text.contains("Uphill: "))
        #expect(text.contains("Mile 1: 8:56"))
        #expect(text.contains("Last 0.50 mi: 4:28"))
    }

    @Test func leavesOutAnUnknownDistance() {
        let run = RunAnalysis(RunRecording(startedAt: recording.startedAt, elapsed: 1800))
        #expect(run.knownDistance == nil)
        #expect(ShareText.make(for: run, weather: nil, format: RunFormat(units: .miles)) == "I ran for 30:00")
    }

    @Test func saysWhenCaloriesAreEstimated() {
        var recording = recording
        recording.energy = []
        let text = ShareText.make(
            for: RunAnalysis(recording, bodyMass: 70), weather: nil, format: RunFormat(units: .kilometers)
        )
        #expect(text.contains("about "))
        #expect(text.contains("Km 1: "))
    }

    @Test func formatsUnits() {
        let miles = RunFormat(units: .miles), kilometers = RunFormat(units: .kilometers)
        #expect(miles.pace(1609.344 / 480) == "8:00 /mi")
        #expect(kilometers.pace(1000 / 299.7) == "5:00 /km")
        #expect(miles.pace(0) == nil)
        #expect(miles.duration(3725) == "1:02:05")
        #expect(miles.height(100) == "328 ft")
        #expect(miles.height(658) == "2,159 ft")
        #expect(kilometers.height(-1005) == "-1,005 m")
        #expect(kilometers.temperature(-3.4) == "-3°C")
    }

    @Test func formatsSums() {
        let miles = RunFormat(units: .miles), kilometers = RunFormat(units: .kilometers)
        #expect(kilometers.total(18_440) == "18.4 km" && kilometers.total(0) == "0.0 km")
        #expect(kilometers.total(99_960) == "100 km" && kilometers.total(2_204_300) == "2,204 km")
        #expect(miles.goal(20 * 1609.344) == "20 mi" && miles.goal(30_000) == "19 mi")
        #expect(kilometers.totalDuration(0) == "0 min" && kilometers.totalDuration(3599) == "1 h 0 min")
        #expect(kilometers.height(1_234_567) == "1,234,567 m" && kilometers.height(-1_000_005) == "-1,000,005 m")
        #expect(kilometers.height(999) == "999 m" && kilometers.height(100_000) == "100,000 m")
        #expect(kilometers.totalDuration(25_500) == "7 h 5 min" && kilometers.totalDuration(4_356_000) == "1,210 h")
    }

    @Test func namesRecordDistances() {
        let miles = RunFormat(units: .miles), kilometers = RunFormat(units: .kilometers)
        let short = ["400 m", "500 m", "1 km", "1 mi", "2 km", "3 km", "5 km", "10 km"]
        #expect(BestEffort.distances.map(miles.recordDistance) == short + ["13.1 mi", "26.2 mi"])
        #expect(BestEffort.distances.map(kilometers.recordDistance) == short + ["21.1 km", "42.2 km"])
        let effort = BestEffort(distance: 5000, time: 1504, start: 0)
        #expect(miles.recordTime(effort, isRace: false) == "~25:04" && miles.recordTime(effort, isRace: true) == "25:04")
        #expect(miles.spokenRecordTime(effort, isRace: false) == "about 25 minutes 4 seconds")
    }

    @Test func readsHumidityAsFractionOrPercentage() {
        #expect(Weather(temperature: nil, humidity: 59)?.humidity == 0.59)
        #expect(Weather(temperature: nil, humidity: 0.59)?.humidity == 0.59)
        #expect(Weather(temperature: nil, humidity: nil) == nil)
    }
}

@Suite struct RouteShapeTests {
    /// Runs in a circle 4.8 km around, starting and ending at home.
    private func loop(laps: Double = 1) -> RunRecording {
        SyntheticRun(legs: [.init(meters: 4800 * laps, grade: 0, speed: 3)], turn: 360 / 1600).recording()
    }
    private let keys = (0..<40).map { PrivacyKey(value: $0 &* 0x1234_5678_9ABC_DEF1) }

    private func drawn(_ recording: RunRecording, _ key: PrivacyKey) -> [RoutePoint] {
        RouteShape.visible(recording, key: key).flatMap { $0 }
    }

    @Test func alwaysHides200MetersAroundHome() throws {
        let recording = loop()
        let home = try #require(recording.route.first)
        for key in keys {
            let shift = key.center(near: home).distance(to: home)
            #expect((49.9...150.1).contains(shift))
            let nearest = try #require(drawn(recording, key).map { $0.distance(to: home) }.min())
            #expect(nearest >= 200)
        }
    }

    @Test func theGapIsNotCenteredOnHome() throws {
        let recording = loop()
        let home = try #require(recording.route.first)
        let gaps = try keys.map { key in
            let line = drawn(recording, key)
            let ends = (try #require(line.first), try #require(line.last))
            return abs(ends.0.distance(to: home) - ends.1.distance(to: home))
        }
        // Different phones see different gaps, and most are clearly lopsided.
        #expect(gaps.filter { $0 > 20 }.count > keys.count / 2)
    }

    @Test func theSamePlaceAlwaysMovesTheSameWay() throws {
        let home = try #require(loop().route.first)
        var nearby = home
        nearby.latitude += 0.00005
        let a = keys[3].center(near: home), b = keys[3].center(near: nearby)
        #expect(abs(a.distance(to: b) - home.distance(to: nearby)) < 0.1)
    }

    @Test func aBadFirstFixStillHidesHome() throws {
        var recording = loop(laps: 1.5)
        let home = recording.route[1]
        recording.route[0].latitude += 0.018
        // Home is passed again after one lap and must stay hidden there too.
        for key in keys {
            let nearest = try #require(drawn(recording, key).map { $0.distance(to: home) }.min())
            #expect(nearest >= 200)
        }
    }

    /// A one-way run, so a wrong start isn't covered by the finish.
    private var oneWay: RunRecording { SyntheticRun(legs: [.init(meters: 5000, grade: 0, speed: 3)]).recording() }

    @Test(arguments: [(bad: 1, pause: 1.5), (bad: 5, pause: 8.5)])
    func badFixesBeforeAnEarlyPauseStillHideHome(bad: Int, pause: Double) throws {
        var recording = oneWay
        let home = try #require(recording.route.first)
        for index in 0..<bad { recording.route[index].latitude += 0.018 }
        recording.pauses = [Span(start: pause, end: pause + 0.4)]
        for key in keys {
            #expect(try #require(drawn(recording, key).map { $0.distance(to: home) }.min()) >= 200)
        }
    }

    @Test func aStartThatDriftsIntoPlaceStillHidesHome() throws {
        var recording = oneWay
        let home = try #require(recording.route.first)
        for index in 0..<20 { recording.route[index].longitude += 0.0021 * Double(20 - index) / 20 }
        for key in keys {
            #expect(try #require(drawn(recording, key).map { $0.distance(to: home) }.min()) >= 200)
        }
    }

    @Test(arguments: [true, false]) func aLateGPSLockStillHidesHome(hasDistance: Bool) throws {
        // North for 1.5 km, then back past home and 3 km beyond.
        var recording = SyntheticRun(legs: [.init(meters: 6000, grade: 0, speed: 3)]).recording()
        let home = try #require(recording.route.first)
        for index in recording.route.indices {
            let time = recording.route[index].time
            if time > 500 { recording.route[index].latitude = home.latitude + (1500 - (time - 500) * 3) / 111_195 }
            if time < 100 { recording.route[index].accuracy = 65 }
        }
        if !hasDistance { recording.distance = [] }
        for key in keys {
            let line = drawn(recording, key)
            #expect(try #require(line.map { $0.distance(to: home) }.min()) >= 200)
        }
    }

    @Test func noLineCrossesHomeWhereGPSWasLost() throws {
        // Out 1.5 km, back past home and 1.5 km beyond.
        var recording = SyntheticRun(legs: [.init(meters: 6000, grade: 0, speed: 3)]).recording()
        let home = try #require(recording.route.first)
        for index in recording.route.indices where recording.route[index].time > 500 {
            let north = 1500 - (recording.route[index].time - 500) * 3
            recording.route[index].latitude = home.latitude + north / 111_195
        }
        recording.route.removeAll { (600..<1300).contains($0.time) }
        for line in RouteShape.visible(recording, key: keys[1]) {
            for (a, b) in zip(line, line.dropFirst()) { #expect(home.distance(toLineFrom: a, to: b) >= 199) }
        }
    }

    @Test func hidesHomeWhenPassingItAgain() throws {
        #expect(try #require(RouteShape(loop(laps: 2), key: keys[1])).lines.count == 2)
    }

    @Test func fitsInTheUnitSquare() throws {
        for point in try #require(RouteShape(loop(), key: keys[1])).lines.joined() {
            #expect((-1e-9...1 + 1e-9).contains(point.x))
            #expect((-1e-9...1 + 1e-9).contains(point.y))
        }
    }

    @Test func drawsNothingForAShortRun() {
        var short = loop()
        short.route = Array(short.route.prefix(50))
        #expect(RouteShape(short, key: keys[1]) == nil)
        short.route = []
        #expect(RouteShape(short, key: keys[1]) == nil)
    }
}
