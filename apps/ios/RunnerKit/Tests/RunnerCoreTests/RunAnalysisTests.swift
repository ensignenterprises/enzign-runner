import Testing
@testable import RunnerCore

/// 1 km flat, 800 m up at 5%, 600 m down at 4%, 700 m flat.
private let hilly = SyntheticRun(legs: [
    .init(meters: 1000, grade: 0, speed: 3.2, bpm: 145, burn: 11),
    .init(meters: 800, grade: 0.05, speed: 2.5, bpm: 168, burn: 14),
    .init(meters: 600, grade: -0.04, speed: 3.8, bpm: 150, burn: 9),
    .init(meters: 700, grade: 0, speed: 3.1, bpm: 148, burn: 11),
])

private func isClose(_ value: Double?, _ expected: Double, within tolerance: Double) -> Bool {
    guard let value else { return false }
    return abs(value - expected) <= tolerance
}

@Suite struct SectionTests {
    @Test func findsEachHill() throws {
        let run = RunAnalysis(hilly.recording())
        #expect(run.sections.map(\.terrain) == [.flat, .uphill, .downhill, .flat])
        for (section, end) in zip(run.sections, [1000.0, 1800, 2400, 3100]) {
            #expect(isClose(section.stretch.end, end, within: 40))
        }
    }

    @Test func measuresTheClimb() throws {
        let run = RunAnalysis(hilly.recording())
        let up = try #require(run.sections.first { $0.terrain == .uphill }).stretch
        #expect(isClose(up.speed, 2.5, within: 0.08))
        #expect(isClose(up.averageHeartRate, 168, within: 2))
        #expect(isClose(up.energy, 800 / 2.5 / 60 * 14, within: 3))
        #expect(isClose(up.gain, 40, within: 2))
        #expect(isClose(up.grade, 0.05, within: 0.004))
        // Climbing at 2.5 m/s is as hard as running faster on flat ground.
        #expect(try #require(up.flatSpeed) > 3)
    }

    @Test func survivesNoisySensors() {
        var noisy = hilly
        noisy.altitudeNoise = 1.5
        noisy.positionNoise = 2
        let run = RunAnalysis(noisy.recording())
        #expect(run.sections.map(\.terrain) == [.flat, .uphill, .downhill, .flat])
        #expect(isClose(run.total.gain, 40, within: 5))
        #expect(isClose(run.total.loss, 24, within: 5))
    }

    @Test func ignoresSmallBumps() {
        let run = RunAnalysis(SyntheticRun(legs: [
            .init(meters: 800, grade: 0, speed: 3),
            .init(meters: 60, grade: 0.04, speed: 3),
            .init(meters: 60, grade: -0.04, speed: 3),
            .init(meters: 800, grade: 0, speed: 3),
        ]).recording())
        #expect(run.sections.map(\.terrain) == [.flat])
    }

    @Test func partsAddUpToTheRun() throws {
        let run = RunAnalysis(hilly.recording())
        let energy = try #require(run.total.energy)
        for parts in [run.sections.map(\.stretch), run.splits(every: 1000).map(\.stretch)] {
            #expect(isClose(parts.reduce(0) { $0 + $1.distance }, run.total.distance, within: 0.01))
            #expect(isClose(parts.reduce(0) { $0 + $1.time }, run.total.time, within: 0.01))
            #expect(isClose(parts.reduce(0) { $0 + ($1.energy ?? 0) }, energy, within: 0.01))
        }
        #expect(isClose(run.terrain.reduce(0) { $0 + $1.distance }, run.total.distance, within: 0.01))
    }
}

@Suite struct TimeAndDistanceTests {
    @Test func leavesPausesOut() {
        var paused = hilly
        paused.pauseAfterLeg = [0: 300]
        let run = RunAnalysis(paused.recording()), steady = RunAnalysis(hilly.recording())
        #expect(isClose(run.total.time, steady.total.time, within: 0.01))
        #expect(isClose(run.total.energy, steady.total.energy ?? 0, within: 0.1))
        #expect(isClose(run.splits(every: 1000)[1].stretch.time, steady.splits(every: 1000)[1].stretch.time, within: 1.5))
    }

    @Test func splitsAtEachKilometer() {
        let splits = RunAnalysis(hilly.recording()).splits(every: 1000)
        #expect(splits.map(\.number) == [1, 2, 3, 4])
        #expect(splits.map(\.isFull) == [true, true, true, false])
        #expect(isClose(splits[0].stretch.time, 1000 / 3.2, within: 0.5))
        #expect(isClose(splits[3].stretch.distance, 100, within: 0.01))
    }

    @Test func aTinyRemainderJoinsTheLastSplit() {
        let run = RunAnalysis(SyntheticRun(legs: [.init(meters: 2004, grade: 0, speed: 3)]).recording())
        let splits = run.splits(every: 1000)
        #expect(splits.count == 2)
        #expect(splits.last?.isFull == true)
    }

    @Test func usesGPSWhenDistanceIsTooCoarse() {
        var recording = hilly.recording()
        recording.distance = [Measured(start: 0, end: recording.elapsed, amount: 3100)]
        let run = RunAnalysis(recording)
        #expect(run.sections.map(\.terrain) == [.flat, .uphill, .downhill, .flat])
        #expect(isClose(run.splits(every: 1000)[0].stretch.time, 1000 / 3.2, within: 3))
    }

    @Test func ignoresGPSJumps() {
        var recording = hilly.recording()
        recording.distance = []
        recording.totalDistance = nil
        recording.route[500].latitude += 0.02
        #expect(isClose(RunAnalysis(recording).total.distance, 3100, within: 15))
    }

    @Test func treadmillRunsHaveSplitsButNoHills() {
        var recording = hilly.recording()
        recording.route = []
        let run = RunAnalysis(recording)
        #expect(run.sections.isEmpty && run.terrain.isEmpty)
        #expect(run.total.gain == nil)
        #expect(run.splits(every: 1000).count == 4)
        #expect(isClose(run.total.averageHeartRate, 153, within: 3))
    }

    @Test func emptyRecordingsDoNotCrash() {
        let start = hilly.recording().startedAt
        for recording in [RunRecording(startedAt: start, elapsed: 0), RunRecording(startedAt: start, elapsed: 600)] {
            let run = RunAnalysis(recording, bodyMass: 70)
            #expect(run.points.isEmpty)
            #expect(run.splits(every: 1000).isEmpty)
            #expect(run.energySource == nil)
        }
    }
}

@Suite struct EffortTests {
    @Test func estimatesCaloriesOnlyWhenMissing() {
        var recording = hilly.recording()
        #expect(RunAnalysis(recording, bodyMass: 70).energySource == .recorded)
        recording.energy = []
        #expect(RunAnalysis(recording).total.energy == nil)
        let estimate = RunAnalysis(recording, bodyMass: 70)
        #expect(estimate.energySource == .estimated)
        // Running takes roughly 1 kcal per kg per km.
        #expect(isClose(estimate.total.energy, 70 * 3.1, within: 45))
    }

    @Test func heartRateIsMissingWhereItWasNotMeasured() {
        var recording = hilly.recording()
        recording.heartRate.removeAll { $0.time > 400 }
        let splits = RunAnalysis(recording).splits(every: 1000)
        #expect(splits[0].stretch.averageHeartRate != nil)
        #expect(splits[2].stretch.averageHeartRate == nil)
    }

    @Test func chartsFollowTheRun() throws {
        let points = RunAnalysis(hilly.recording()).points
        let climb = try #require(points.first { $0.distance >= 1400 })
        #expect(isClose(climb.speed, 2.5, within: 0.05))
        #expect(isClose(climb.heartRate, 168, within: 1))
        #expect(isClose(climb.grade, 0.05, within: 0.005))
        #expect(isClose(climb.energyRate, 14, within: 0.3))
        #expect(isClose(points.last?.distance, 3100, within: 0.01))
    }
}
