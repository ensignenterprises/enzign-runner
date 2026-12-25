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
        #expect(kilometers.temperature(-3.4) == "-3°C")
    }

    @Test func readsHumidityAsFractionOrPercentage() {
        #expect(Weather(temperature: nil, humidity: 59)?.humidity == 0.59)
        #expect(Weather(temperature: nil, humidity: 0.59)?.humidity == 0.59)
        #expect(Weather(temperature: nil, humidity: nil) == nil)
    }
}

@Suite struct RouteShapeTests {
    /// A loop about 1.9 km around that ends where it began.
    private let loop = SyntheticRun(
        legs: [.init(meters: 1885, grade: 0, speed: 3)], turn: 360 / (1885 / 3)
    ).recording().route

    @Test func hidesTheStartAndFinish() throws {
        let start = try #require(loop.first)
        let hidden = loop.filter { $0.distance(to: start) <= 200 }
        #expect(hidden.count > 100)

        let shape = try #require(RouteShape(loop))
        #expect(shape.lines.count == 1)
        let line = try #require(shape.lines.first)
        let (first, last) = (try #require(line.first), try #require(line.last))
        // The loop stays open where it passes the start.
        #expect(abs(first.x - last.x) + abs(first.y - last.y) > 0.3)
    }

    @Test func hidesHomeWhenPassingItAgain() throws {
        let twice = SyntheticRun(
            legs: [.init(meters: 3770, grade: 0, speed: 3)], turn: 360 / (1885 / 3)
        ).recording().route
        #expect(try #require(RouteShape(twice)).lines.count == 2)
    }

    @Test func fitsInTheUnitSquare() throws {
        for point in try #require(RouteShape(loop)).lines.joined() {
            #expect((-1e-9...1 + 1e-9).contains(point.x))
            #expect((-1e-9...1 + 1e-9).contains(point.y))
        }
    }

    @Test func drawsNothingForAShortRun() {
        #expect(RouteShape(Array(loop.prefix(50))) == nil)
        #expect(RouteShape([]) == nil)
    }
}
