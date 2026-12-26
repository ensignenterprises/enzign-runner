import Foundation
import Testing
@testable import RunnerCore

@Suite struct BestEffortTests {
    private func efforts(_ run: SyntheticRun, over distances: [Double]) -> [BestEffort] {
        RunAnalysis(run.recording()).bestEfforts(over: distances)
    }

    @Test func findsTheFastestPart() throws {
        let run = SyntheticRun(legs: [
            .init(meters: 1500, grade: 0, speed: 3), .init(meters: 1000, grade: 0, speed: 4),
            .init(meters: 1500, grade: 0, speed: 3),
        ])
        let best = try #require(efforts(run, over: [1000]).first)
        #expect(abs(best.time - 250) < 1)
        #expect(abs(best.start - 1500) < 5)
        #expect(abs(best.speed - 4) < 0.02)
        // The fastest 2 km has the fast part anywhere inside it.
        #expect(abs(try #require(efforts(run, over: [2000]).first).time - 250 - 1000.0 / 3) < 1)
    }

    @Test func anEffortIsAPartOfItsRun() throws {
        let run = RunAnalysis(SyntheticRun(legs: [
            .init(meters: 1000, grade: 0, speed: 3), .init(meters: 1000, grade: 0, speed: 4),
        ]).recording())
        let effort = try #require(run.bestEfforts(over: [1000]).first), part = run.stretch(of: effort)
        #expect(part.start == effort.start && part.end <= run.total.end)
        #expect(abs(part.speed - effort.speed) < 0.02)
    }

    @Test func standingBeforeTheStartDoesNotCount() throws {
        for paused in [false, true] {
            var run = SyntheticRun(legs: [
                .init(meters: 1000, grade: 0, speed: 1000.0 / 300), .init(meters: 1000, grade: 0, speed: 1000.0 / 240),
            ])
            if paused { run.pauseAfterLeg = [0: 120] } else { run.restAfterLeg = [0: 120] }
            #expect(abs(try #require(efforts(run, over: [1000]).first).time - 240) < 1.5)
            // Stopping on the way does.
            #expect(abs(try #require(efforts(run, over: [2000]).first).time - 660) < 1)
        }
    }

    @Test func matchesASlowSearch() throws {
        var random = SeededRandom(seed: 3)
        for _ in 0..<12 {
            var run = SyntheticRun(legs: (0..<8).map { _ in
                .init(meters: 300 + random.next(within: 200), grade: 0, speed: 3.2 + random.next(within: 1.2))
            })
            run.restAfterLeg = [2: 40 + random.next(within: 30)]
            run.pauseAfterLeg = [5: 60 + random.next(within: 50)]
            let recording = run.recording()
            // Clock time at every meter, from the legs themselves.
            var arrivals: [Double] = [], departures: [Double] = [], time = 0.0, meters = 0.0
            for (index, leg) in run.legs.enumerated() {
                while Double(arrivals.count) <= meters + leg.meters {
                    let at = time + (Double(arrivals.count) - meters) / leg.speed
                    arrivals.append(at)
                    departures.append(at)
                }
                time += leg.meters / leg.speed + (run.restAfterLeg[index] ?? 0) + (run.pauseAfterLeg[index] ?? 0)
                meters += leg.meters
            }
            let expected = try #require((0..<(arrivals.count - 1000)).map { arrivals[$0 + 1000] - departures[$0] }.min())
            let found = try #require(RunAnalysis(recording).bestEfforts(over: [1000]).first)
            #expect(abs(found.time - expected) < 2)
        }
    }

    @Test func skipsWhatCanNotBeTrusted() {
        let steady = SyntheticRun(legs: [.init(meters: 3000, grade: 0, speed: 3)])
        #expect(efforts(steady, over: [1000]).count == 1)
        #expect(efforts(steady, over: [5000]).isEmpty)

        var indoor = steady.recording()
        indoor.isIndoor = true
        #expect(RunAnalysis(indoor).bestEfforts(over: [1000]).isEmpty)

        // Health says 8% more than was measured.
        var stretched = steady.recording()
        stretched.totalDistance = 3240
        #expect(RunAnalysis(stretched).bestEfforts(over: [1000]).isEmpty)

        let downhill = SyntheticRun(legs: [.init(meters: 3000, grade: -0.03, speed: 3)])
        #expect(efforts(downhill, over: [1000]).isEmpty)
    }

    @Test func aDriveHomeIsNoRecord() throws {
        let run = SyntheticRun(legs: [
            .init(meters: 3000, grade: 0, speed: 3), .init(meters: 2000, grade: 0, speed: 11),
        ])
        let best = try #require(efforts(run, over: [1000]).first)
        #expect(best.end <= 3010)
        #expect(abs(best.speed - 3) < 0.05)
        #expect(efforts(run, over: [5000]).isEmpty)
    }

    /// 9 m/s is too slow to stand out over 100 m, but nobody holds it for a kilometer.
    @Test(arguments: [8.0, 9, 11.5]) func aSlowDriveHomeIsNoRecord(speed: Double) {
        let run = SyntheticRun(legs: [
            .init(meters: 4000, grade: 0, speed: 3), .init(meters: 2000, grade: 0, speed: speed),
        ])
        #expect(efforts(run, over: [5000]).isEmpty)
        #expect(abs((efforts(run, over: [1000]).first?.speed ?? 0) - 3) < 0.2)
    }

    @Test func hikesHaveTheirOwnDistances() {
        var outing = SyntheticRun(legs: [.init(meters: 5200, grade: 0, speed: 1.3)])
        #expect(RunAnalysis(outing.recording()).bestEfforts().map(\.distance) == [400, 500, 1000, 1609.344, 2000, 3000, 5000])
        outing.activity = .hike
        let efforts = RunAnalysis(outing.recording()).bestEfforts()
        #expect(efforts.map(\.distance) == [1000, 1609.344, 5000])
        #expect(efforts.allSatisfy { abs($0.speed - 1.3) < 0.01 })
    }

    @Test func aRestOnTheWayCountsInAHike() throws {
        let hike = SyntheticRun(
            activity: .hike, legs: [.init(meters: 2500, grade: 0, speed: 1.25), .init(meters: 2500, grade: 0, speed: 1.25)],
            restAfterLeg: [0: 600]
        )
        #expect(abs(try #require(efforts(hike, over: [5000]).first).time - 4600) < 2)
        #expect(abs(try #require(efforts(hike, over: [1000]).first).time - 800) < 2)
    }

    /// Going up counts, and so does as much of the way down as was climbed.
    @Test func theWayDownIsNoHikeRecord() throws {
        let hike = SyntheticRun(activity: .hike, legs: [
            .init(meters: 3000, grade: 0.1, speed: 0.8), .init(meters: 3000, grade: -0.1, speed: 1.4),
        ])
        let best = try #require(efforts(hike, over: [1000]).first)
        #expect(best.start < 3000 && best.end > 3000 && best.end < 3600)
    }

    /// Forgetting to stop the watch at the trailhead. Every one of these is slow
    /// enough for a run.
    @Test(arguments: [4.5, 5.5, 11]) func aDriveHomeIsNoHikeRecord(speed: Double) {
        let hike = SyntheticRun(activity: .hike, legs: [
            .init(meters: 4000, grade: 0, speed: 1.2), .init(meters: 3000, grade: 0, speed: speed),
        ])
        #expect(efforts(hike, over: [5000]).isEmpty)
        #expect(abs((efforts(hike, over: [1000]).first?.speed ?? 0) - 1.2) < 0.1)
        #expect(RunAnalysis(hike.recording()).hasRide == true)
    }

    @Test func aJogOrAJumpIsNoRide() {
        var hike = SyntheticRun(activity: .hike, legs: [
            .init(meters: 3000, grade: 0, speed: 1.2), .init(meters: 300, grade: 0, speed: 4.2), .init(meters: 3000, grade: 0, speed: 1.2),
        ]).recording()
        #expect(RunAnalysis(hike).hasRide == false)
        hike.distance[300].amount += 57
        hike.totalDistance = 6357
        #expect(RunAnalysis(hike).hasRide == false)
        // Only the total is known.
        (hike.distance, hike.route) = ([], [])
        #expect(RunAnalysis(hike).hasRide == nil)
    }

    @Test func wobblyGPSAloneStillHasHikeRecords() {
        var hike = SyntheticRun(activity: .hike, legs: [.init(meters: 3000, grade: 0, speed: 1.2)])
        hike.positionNoise = 3
        hike.altitudeNoise = 2
        var recording = hike.recording()
        recording.distance = []
        recording.totalDistance = nil
        let efforts = RunAnalysis(recording).bestEfforts(over: [1000])
        #expect(efforts.count == 1 && efforts.allSatisfy { abs($0.speed - 1.2) < 0.15 })
    }

    @Test func wobblyGPSAloneStillHasRecords() throws {
        var run = SyntheticRun(legs: [.init(meters: 3000, grade: 0, speed: 3)])
        run.positionNoise = 3
        run.altitudeNoise = 2
        var recording = run.recording()
        recording.distance = []
        recording.totalDistance = nil
        let efforts = RunAnalysis(recording).bestEfforts(over: [400, 1000])
        #expect(efforts.count == 2)
        #expect(efforts.allSatisfy { abs($0.speed - 3) < 0.25 })
    }

    @Test func aJumpInDistanceIsNoRecord() throws {
        let steady = SyntheticRun(legs: [.init(meters: 1500, grade: 0, speed: 3), .init(meters: 1500, grade: 0, speed: 3)])
        var jump = steady.recording()
        jump.distance[300].amount += 57
        jump.totalDistance = 3057
        // The same, saved while the watch was paused.
        var paused = steady
        paused.pauseAfterLeg = [0: 60]
        var whilePaused = paused.recording()
        whilePaused.distance.append(Measured(start: 520, end: 540, amount: 60))
        whilePaused.totalDistance = 3060
        for recording in [jump, whilePaused] {
            let best = try #require(RunAnalysis(recording).bestEfforts(over: [400]).first)
            #expect(abs(best.time - 400.0 / 3) < 1)
        }
    }

    @Test func anUnknownDropIsNoRecord() {
        var recording = SyntheticRun(legs: [.init(meters: 3000, grade: -0.05, speed: 4)]).recording()
        for index in recording.route.indices where (200..<500).contains(recording.route[index].time) {
            recording.route[index].altitudeAccuracy = -1
        }
        #expect(RunAnalysis(recording).bestEfforts(over: [1000]).isEmpty)
    }

    @Test func standingAfterTheFinishDoesNotCount() throws {
        var run = SyntheticRun(legs: [.init(meters: 4999.995, grade: 0, speed: 3.3)])
        run.restAfterLeg = [0: 300]
        #expect(abs(try #require(efforts(run, over: [5000]).first).time - 5000 / 3.3) < 1)
    }

    @Test func aRunOfExactlyOneDistanceCounts() throws {
        let run = SyntheticRun(legs: [.init(meters: 5000, grade: 0, speed: 3.3)])
        #expect(abs(try #require(efforts(run, over: [5000]).first).time - 5000 / 3.3) < 0.5)
    }
}

@Suite struct RecordsTests {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ time: Double, daysLater: Double, distance: Double = 5000) -> Records.Entry {
        .init(
            run: UUID(), startedAt: day + daysLater * 86_400,
            efforts: [BestEffort(distance: distance, time: time, start: 0)]
        )
    }

    @Test func ranksTheFastest() {
        let runs = [entry(1500, daysLater: 0), entry(1440, daysLater: 3), entry(1500, daysLater: 5), entry(1600, daysLater: 9)]
        let records = Records(runs)
        #expect(records.distances == [5000])
        // The first to run a time holds it.
        #expect(records.best(5000).map(\.run) == [runs[1].run, runs[0].run, runs[2].run])
        #expect(records.rank(of: runs[3].run, over: 5000) == 4)
        #expect(records.rank(of: runs[3].run, over: 1000) == nil)
        #expect(records.held(by: runs[1].run) == [5000] && records.held(by: runs[0].run).isEmpty)
    }

    @Test func aRejectedRecordIsGone() {
        let fast = entry(900, daysLater: 0), real = entry(1500, daysLater: 1)
        let records = Records([fast, real], rejected: [.init(run: fast.run, distance: 5000)])
        #expect(records.best(5000).map(\.run) == [real.run])
        #expect(Records([fast], rejected: [.init(run: fast.run, distance: 5000)]).distances.isEmpty)
    }
}
