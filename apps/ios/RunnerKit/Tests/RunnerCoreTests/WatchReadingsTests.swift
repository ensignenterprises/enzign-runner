import Foundation
import Testing
@testable import RunnerCore

struct WatchReadingsTests {
    @Test func oldRunsRespectPausesAndCoverage() {
        var run = RunRecording(startedAt: .now, elapsed: 600, pauses: [Span(start: 120, end: 180)])
        let beat = Measured(start: 30, end: 30, amount: 132)
        let energy = Measured(start: 0, end: 90, amount: 10)
        run.fillMissingWatchData(
            pulse: [beat, beat, Measured(start: 150, end: 150, amount: 180)],
            calories: [energy, energy, Measured(start: 60, end: 100, amount: 5),
                       Measured(start: 100, end: 190, amount: 12), Measured(start: 590, end: 610, amount: 3)]
        )
        #expect(run.heartRate == [HeartRateSample(time: 30, bpm: 132)])
        #expect(run.energy == [energy])
        #expect(RunAnalysis(run).total.energy == nil)
        #expect(RunAnalysis(run).total.averageHeartRate == nil)
    }

    @Test func fillsOnlyMissingMetrics() {
        var run = RunRecording(startedAt: .now, elapsed: 60, heartRate: [HeartRateSample(time: 30, bpm: 120)])
        let energy = Measured(start: 0, end: 60, amount: 8)
        run.fillMissingWatchData(pulse: [Measured(start: 30, end: 30, amount: 150)], calories: [energy])
        #expect(run.heartRate.first?.bpm == 120)
        #expect(RunAnalysis(run).total.energy == 8)
    }

    @Test func journalReplaysCumulativeUpdatesOnlyOnce() throws {
        let start = Date.now
        func update(_ time: Double, _ amount: Double) -> RunRecorder.Event {
            .watch(WatchUpdate(date: start + time, pulseDate: start + time, bpm: 145, calories: amount))
        }
        let events: [RunRecorder.Event] = [
            .started(.run, at: start), update(0, 0), update(10, 2), update(10, 2), update(5, 1),
            .paused(time: 11), update(15, 3), .resumed(time: 25), update(26, 4), update(36, 6), .finished(time: 40)
        ]
        let data = try JSONEncoder().encode(events)
        let recorder = try #require(RunRecorder(JSONDecoder().decode([RunRecorder.Event].self, from: data)))
        #expect(recorder.recording().heartRate.map(\.time) == [0, 10, 26, 36])
        #expect(recorder.recording().energy.map(\.amount) == [2, 2, 2])
        #expect(recorder.recording().energy[1].span == Span(start: 25, end: 26))
    }

    @Test func firstIncrementAndLateHealthSync() {
        let start = Date.now
        var recorder = RunRecorder(.run, startedAt: start)
        recorder.apply(.watch(WatchUpdate(date: start + 10, pulseDate: start + 5, bpm: 125, calories: 3)))
        let live = recorder.recording()
        #expect(live.energy == [Measured(start: 0, end: 10, amount: 3)])
        var run = RunRecording(startedAt: start, elapsed: 120)
        let full = Measured(start: 0, end: 120, amount: 20)
        run.recoverWatchData(live: live.heartRate, energy: live.energy,
                             pulse: [Measured(start: 30, end: 30, amount: 120), Measured(start: 90, end: 90, amount: 140)],
                             calories: [full])
        #expect(run.energy == [full])
        #expect(run.heartRate.map(\.time) == [5, 30, 90])
    }

    @Test func complementaryStreamsFillGapsWithoutCountingTheSameCaloriesTwice() {
        var run = RunRecording(startedAt: .now, elapsed: 120)
        let first = Measured(start: 0, end: 60, amount: 8)
        let second = Measured(start: 60, end: 120, amount: 12)
        run.recoverWatchData(
            live: [HeartRateSample(time: 30, bpm: 125)], energy: [first],
            pulse: [Measured(start: 30, end: 30, amount: 125), Measured(start: 90, end: 90, amount: 140)],
            calories: [second]
        )
        #expect(run.heartRate.map(\.time) == [30, 90])
        #expect(run.energy == [first, second])
        #expect(RunAnalysis(run).total.energy == 20)

        var overlap = RunRecording(startedAt: .now, elapsed: 120)
        overlap.recoverWatchData(live: [], energy: [first, second], pulse: [],
                                 calories: [Measured(start: 30, end: 90, amount: 10)])
        #expect(overlap.energy == [first, second])
    }
}
