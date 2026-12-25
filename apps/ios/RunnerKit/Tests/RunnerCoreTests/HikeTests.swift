import Testing
@testable import RunnerCore

@Suite struct HikeTests {
    /// 4 km up at 12%, a 30-minute rest at the top, 4 km back down.
    private let mountain = SyntheticRun(
        activity: .hike,
        legs: [
            .init(meters: 4000, grade: 0.12, speed: 0.9, bpm: 135, burn: 8),
            .init(meters: 4000, grade: -0.12, speed: 1.2, bpm: 110, burn: 5),
        ],
        restAfterLeg: [0: 1800]
    )

    @Test func restingDoesNotSlowThePace() {
        let hike = RunAnalysis(mountain.recording())
        let walking = 4000 / 0.9 + 4000 / 1.2
        #expect(abs(hike.total.time - walking - 1800) < 1)
        #expect(abs(hike.total.movingTime - walking) < 15)
        #expect(hike.sections.map(\.terrain) == [.uphill, .downhill])
        #expect(abs(hike.sections[0].stretch.speed - 0.9) < 0.02)
        #expect(abs(hike.sections[1].stretch.speed - 1.2) < 0.02)
    }

    @Test(arguments: 0..<10, [60.0, 65, 90]) func aShortRestCounts(offset: Int, rest: Double) {
        let first = 1000 + Double(offset) * 1.3
        var recording = SyntheticRun(
            activity: .hike,
            legs: [.init(meters: first, grade: 0, speed: 1), .init(meters: 1000, grade: 0, speed: 1)],
            restAfterLeg: [0: rest]
        ).recording()
        func measured() -> Double {
            let total = RunAnalysis(recording).total
            return total.time - total.movingTime
        }
        #expect(abs(measured() - rest) <= 3)
        // GPS can go quiet during a rest too.
        recording.route.removeAll { $0.time > first && $0.time < first + rest }
        #expect(abs(measured() - rest) <= 3)
    }

    @Test func runsCountStandingStill() {
        var run = mountain
        run.activity = .run
        let total = RunAnalysis(run.recording()).total
        #expect(total.movingTime == total.time)
    }

    @Test func smallRisesStayPartOfTheHike() {
        let hike = RunAnalysis(SyntheticRun(activity: .hike, legs: [
            .init(meters: 1500, grade: 0, speed: 1.2),
            .init(meters: 200, grade: 0.05, speed: 1),
            .init(meters: 200, grade: -0.05, speed: 1.3),
            .init(meters: 1500, grade: 0, speed: 1.2),
        ]).recording())
        #expect(hike.sections.map(\.terrain) == [.flat])
    }

    @Test func hikingUsesTheWalkingCost() throws {
        var hike = mountain.recording()
        hike.energy = []
        var run = hike
        run.activity = .run
        let walked = try #require(RunAnalysis(hike, bodyMass: 70).total.energy)
        let ran = try #require(RunAnalysis(run, bodyMass: 70).total.energy)
        #expect(walked < ran)
        #expect((400...700).contains(walked))
    }

    @Test func sharesAHikeWithoutListingMiles() {
        let text = ShareText.make(
            for: RunAnalysis(mountain.recording()), weather: nil, format: RunFormat(units: .miles)
        )
        #expect(text.hasPrefix("I hiked 4.97 mi in 2:39:38, "))
        #expect(text.contains(" moving\n"))
        #expect(text.contains("Uphill: "))
        #expect(!text.contains("Mile 1"))
    }

    /// Twelve hours with a reading every second.
    @Test func handlesAVeryLongHike() {
        let legs = (0..<12).map { SyntheticRun.Leg(meters: 3600, grade: $0 % 2 == 0 ? 0.08 : -0.08, speed: 1) }
        let recording = SyntheticRun(activity: .hike, legs: legs).recording()
        #expect(recording.route.count > 43_000)
        let clock = ContinuousClock()
        var hike: RunAnalysis?
        let took = clock.measure { hike = RunAnalysis(recording) }
        #expect(hike?.sections.count == 12)
        #expect(took < .seconds(10), "took \(took)")
    }
}
