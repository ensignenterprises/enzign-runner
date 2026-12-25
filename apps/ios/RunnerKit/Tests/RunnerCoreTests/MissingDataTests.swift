import Testing
@testable import RunnerCore

/// Missing readings must stay missing, never turn into made-up numbers.
@Suite struct MissingDataTests {
    private let steady = SyntheticRun(legs: [.init(meters: 5000, grade: 0, speed: 3.33, bpm: 150, burn: 12)])

    @Test func onlyATotalGivesNoSplits() {
        var recording = steady.recording()
        recording.route = []
        for distance in [[], [Measured(start: 0, end: recording.elapsed, amount: 5000)]] {
            recording.distance = distance
            let run = RunAnalysis(recording)
            #expect(run.total.distance == 5000)
            #expect(run.splits(every: 1000).isEmpty && run.points.isEmpty && run.sections.isEmpty)
            #expect(!ShareText.make(for: run, weather: nil, format: RunFormat(units: .kilometers)).contains("Km 1"))
        }
    }

    @Test func distanceThatStopsEarlyGivesNoSplits() {
        var recording = steady.recording()
        recording.route = []
        recording.distance.removeAll { $0.span.start > 600 }
        #expect(RunAnalysis(recording).splits(every: 1000).isEmpty)
    }

    @Test func aFewHeartRateReadingsAreNotAnAverage() {
        var recording = steady.recording()
        recording.heartRate.removeAll { $0.time > 10 }
        #expect(RunAnalysis(recording).total.averageHeartRate == nil)
        recording.heartRate = [HeartRateSample(time: 5, bpm: 100), HeartRateSample(time: 1490, bpm: 180)]
        let run = RunAnalysis(recording)
        #expect(run.total.averageHeartRate == nil && run.total.maxHeartRate == nil)
        #expect(run.points[250].heartRate == nil)
    }

    @Test func heartRateSkipsAShortGap() throws {
        var recording = steady.recording()
        for index in recording.heartRate.indices { recording.heartRate[index].bpm = index < 750 ? 140 : 160 }
        recording.heartRate.removeAll { (600..<900).contains($0.time) }
        let average = try #require(RunAnalysis(recording).total.averageHeartRate)
        #expect(abs(average - 150) < 1)
    }

    @Test func averageHeartRateNeverBeatsTheHighest() throws {
        var recording = steady.recording()
        recording.heartRate = [HeartRateSample(time: 1490, bpm: 180), HeartRateSample(time: 1500, bpm: 140)]
        for split in RunAnalysis(recording).splits(every: 995) {
            guard let average = split.stretch.averageHeartRate else { continue }
            #expect(average <= (try #require(split.stretch.maxHeartRate)))
        }
    }

    @Test func aLostRouteGivesNoHills() {
        var recording = SyntheticRun(legs: [
            .init(meters: 3000, grade: 0, speed: 3), .init(meters: 2000, grade: 0.05, speed: 3),
        ]).recording()
        recording.route.removeAll { $0.time > 300 }
        let run = RunAnalysis(recording)
        #expect(run.sections.isEmpty && run.total.gain == nil)
        #expect(run.splits(every: 1000).count == 5)
    }

    @Test func missingCaloriesAreNotZero() {
        var recording = steady.recording()
        recording.energy.removeAll { $0.span.start > 1100 }
        #expect(RunAnalysis(recording).total.energy == nil)
        #expect(RunAnalysis(recording, bodyMass: 70).energySource == .estimated)

        // A gap that is small for the run but covers most of one split.
        var long = SyntheticRun(legs: [.init(meters: 20000, grade: 0, speed: 3)]).recording()
        long.energy.removeAll { (1000..<1300).contains($0.span.start) }
        let run = RunAnalysis(long)
        #expect(run.energySource == .recorded)
        #expect(run.splits(every: 1000)[3].stretch.energy == nil)
        #expect(run.splits(every: 1000)[8].stretch.energy != nil)
    }

    @Test func aBadFirstFixAddsNoDistance() {
        var recording = steady.recording()
        recording.distance = []
        recording.totalDistance = nil
        recording.route[0].latitude += 0.01
        #expect(abs(RunAnalysis(recording).total.distance - 5000) < 10)
    }

    @Test func climbsAddUpOnAGentleSlope() throws {
        let run = RunAnalysis(SyntheticRun(legs: [.init(meters: 10000, grade: 0.0018, speed: 3)]).recording())
        let total = try #require(run.total.gain)
        #expect(abs(total - 18) < 0.5)
        #expect(abs(run.splits(every: 1000).reduce(0) { $0 + ($1.stretch.gain ?? 0) } - total) < 0.01)
    }

    @Test func roundingDoesNotShortenTheLastSplit() {
        let run = RunAnalysis(SyntheticRun(legs: [.init(meters: 2000, grade: 0, speed: 2.7)]).recording())
        #expect(run.splits(every: 1000).map(\.isFull) == [true, true])
    }

    @Test func theRouteFillsMissingDistance() throws {
        for (activity, totalIsComplete) in [(Activity.run, true), (.hike, true), (.hike, false)] {
            var recording = SyntheticRun(
                activity: activity, legs: [.init(meters: 10000, grade: 0, speed: 1.25)]
            ).recording()
            recording.distance.removeAll { (3200..<4000).contains($0.span.start) }
            if !totalIsComplete {
                recording.distance.removeAll { $0.span.start >= 4000 }
                recording.totalDistance = recording.distance.reduce(0) { $0 + $1.amount }
            }
            let run = RunAnalysis(recording)
            #expect(abs(run.total.distance - 10000) < 60)
            #expect(abs(run.total.movingTime - 8000) < 5)
            for split in run.splits(every: 1000) where split.isFull { #expect(abs(split.stretch.time - 800) < 15) }
        }
    }

    @Test func missingDistanceWithoutARouteGivesNoSplits() {
        var recording = steady.recording()
        recording.route = []
        recording.distance.removeAll { (600..<700).contains($0.span.start) }
        #expect(RunAnalysis(recording).splits(every: 1000).isEmpty)
    }

    @Test func aHiddenHillIsNotFlatGround() {
        var recording = SyntheticRun(legs: [
            .init(meters: 500, grade: 0.05, speed: 3), .init(meters: 500, grade: -0.05, speed: 3),
        ]).recording()
        recording.route.removeAll { (70..<232).contains($0.time) }
        #expect(RunAnalysis(recording).total.gain == nil)
    }

    @Test func chartsLeaveAltitudeGapsEmpty() {
        var recording = steady.recording()
        recording.route.removeAll { (600..<700).contains($0.time) }
        let run = RunAnalysis(recording)
        #expect(run.points[216].altitude == nil && run.points[216].grade == nil)
        #expect(run.points[100].altitude != nil)
    }

    @Test func aLongRestDoesNotHideMissingCalories() {
        var recording = SyntheticRun(
            activity: .hike,
            legs: [.init(meters: 5000, grade: 0, speed: 1), .init(meters: 5000, grade: 0, speed: 1)],
            restAfterLeg: [0: 20000]
        ).recording()
        #expect(RunAnalysis(recording).energySource == .recorded)
        recording.energy.removeAll { $0.span.start < 2500 }
        #expect(RunAnalysis(recording).total.energy == nil)
    }

    @Test(arguments: [(3.0, 1.0), (3, 2), (1, 1), (1, 2)])
    func gpsNoiseAddsLittleDistance(speed: Double, noise: Double) {
        var recording = SyntheticRun(
            legs: [.init(meters: 6000, grade: 0, speed: speed)], positionNoise: noise
        ).recording()
        recording.distance = []
        recording.totalDistance = nil
        #expect(abs(RunAnalysis(recording).total.distance - 6000) < 360)
    }
}
