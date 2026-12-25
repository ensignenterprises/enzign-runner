import Foundation
import Testing
@testable import RunnerCore

private typealias Event = RunRecorder.Event

/// The events a phone would send for a made-up run. Pauses in it are taps on
/// the pause button.
private func events(_ recording: RunRecording, barometer: Bool = false) -> [Event] {
    var events: [(time: Double, event: Event)] = recording.route.map { ($0.time, .location($0)) }
    if barometer {
        // Counts from zero, wherever the run started.
        let ground = recording.route[0].altitude
        events += recording.route.map { ($0.time, .height($0.altitude - ground, session: 0, time: $0.time)) }
    }
    for pause in recording.pauses {
        events += [(pause.start, .paused(time: pause.start)), (pause.end, .resumed(time: pause.end))]
    }
    let sorted = events.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
    return [.started(recording.activity, at: recording.startedAt)] + sorted.map(\.element.event)
        + [.finished(time: recording.elapsed)]
}

private let loop = SyntheticRun(legs: [
    .init(meters: 1500, grade: 0, speed: 3), .init(meters: 800, grade: 0.05, speed: 2.5),
    .init(meters: 1200, grade: -0.03, speed: 3.6),
], turn: 0.1)

private func isClose(_ value: Double?, _ expected: Double, within tolerance: Double) -> Bool {
    value.map { abs($0 - expected) <= tolerance } ?? false
}

@Suite struct RunRecorderTests {
    @Test func measuresARun() throws {
        let recording = loop.recording()
        let recorder = try #require(RunRecorder(events(recording, barometer: true)))
        #expect(isClose(recorder.distance, 3500, within: 15))
        #expect(isClose(recorder.climb, 40, within: 2.5))
        #expect(isClose(recorder.time(at: .distantFuture), recording.elapsed, within: 0.01))
        #expect(recorder.state == .finished)
    }

    @Test func theSavedRunMatchesTheScreen() throws {
        var run = loop
        run.positionNoise = 3
        run.pauseAfterLeg = [0: 120]
        let recorder = try #require(RunRecorder(events(run.recording(), barometer: true)))
        let analysis = RunAnalysis(recorder.recording())
        #expect(isClose(analysis.total.distance, recorder.distance, within: 0.01))
        #expect(isClose(analysis.total.time, recorder.time(at: .distantFuture), within: 0.01))
        #expect(isClose(recorder.distance, 3500, within: 100))
        #expect(!analysis.points.isEmpty && !analysis.sections.isEmpty)
        #expect(RouteTrack(recorder.recording(), analysis)?.lines.count == 2)
    }

    @Test func aPauseStopsTimeAndDistance() throws {
        var recorder = RunRecorder(.run, startedAt: Date(timeIntervalSince1970: 0))
        func point(_ time: Double, _ north: Double) -> Event {
            .location(RoutePoint(
                time: time, latitude: 30 + north / 111_195, longitude: -40, altitude: 0, accuracy: 5, altitudeAccuracy: -1
            ))
        }
        for second in 0...100 { recorder.apply(point(Double(second), Double(second) * 3)) }
        #expect(isClose(recorder.speed(at: Date(timeIntervalSince1970: 100)), 3, within: 0.1))
        recorder.apply(.paused(time: 100))
        let distance = recorder.distance
        #expect(isClose(distance, 300, within: 0.5))
        // Walks 400 m to a shop and back on.
        for second in 101...400 { recorder.apply(point(Double(second), 300 + Double(second - 100))) }
        #expect(recorder.distance == distance)
        #expect(recorder.time(at: Date(timeIntervalSince1970: 400)) == 100)
        #expect(recorder.speed(at: Date(timeIntervalSince1970: 400)) == nil)
        recorder.apply(.resumed(time: 400))
        for second in 401...500 { recorder.apply(point(Double(second), 600 + Double(second - 400) * 3)) }
        recorder.apply(.finished(time: 500))
        #expect(isClose(recorder.distance, 597, within: 1))
        #expect(recorder.time(at: Date(timeIntervalSince1970: 900)) == 200)
        #expect(recorder.trail.filter { $0.count > 1 }.count == 2)
        // Sharing needs to know about the walk to hide home.
        #expect(recorder.recording().route.count == 501)
    }

    @Test func standingStillAddsAlmostNothing() throws {
        var run = SyntheticRun(legs: [.init(meters: 900, grade: 0, speed: 3), .init(meters: 900, grade: 0, speed: 3)])
        run.restAfterLeg = [0: 600]
        run.positionNoise = 3
        let recorder = try #require(RunRecorder(events(run.recording())))
        #expect(isClose(recorder.distance, 1800, within: 60))
        #expect(recorder.climb == nil)
        #expect(recorder.speed(at: recorder.startedAt + 600) == nil)
    }

    @Test func aWildPointAddsNothing() throws {
        var recording = loop.recording()
        recording.route[400].latitude += 0.02
        for index in 700..<703 { recording.route[index].longitude += 0.05 }
        let recorder = try #require(RunRecorder(events(recording)))
        #expect(isClose(recorder.distance, 3500, within: 15))
    }

    @Test func aWrongFirstPositionIsDropped() throws {
        var recording = loop.recording()
        for index in 0..<3 { recording.route[index].latitude += 0.1 }
        let recorder = try #require(RunRecorder(events(recording)))
        #expect(isClose(recorder.distance, 3480, within: 25))
        let first = try #require(recorder.trail.last { $0.count > 1 }?.first)
        #expect(abs(first.latitude - 30) < 0.04)
    }

    @Test func ignoresPointsThatCanNotBeUsed() {
        var recorder = RunRecorder(.hike, startedAt: .now)
        for (time, accuracy) in [(-5.0, 5.0), (1, -1), (2, 80)] {
            recorder.apply(.location(RoutePoint(
                time: time, latitude: 30, longitude: -40, altitude: 0, accuracy: accuracy, altitudeAccuracy: 3
            )))
        }
        #expect(recorder.recording().route.isEmpty && recorder.trail.isEmpty)
        recorder.apply(.finished(time: 60))
        #expect(RunAnalysis(recorder.recording()).knownDistance == nil)
    }

    @Test func theBarometerSmoothsTheHills() throws {
        var run = loop
        run.altitudeNoise = 12
        let noisy = run.recording(), clean = loop.recording()
        var all = events(noisy).filter { if case .location = $0 { true } else { false } }
        all += clean.route.map { .height($0.altitude - 340, session: 0, time: $0.time) }
        let recorder = try #require(RunRecorder([.started(.run, at: noisy.startedAt)] + all + [.finished(time: noisy.elapsed)]))
        let heights = recorder.recording().route
        for index in stride(from: 0, to: heights.count, by: 50) {
            #expect(abs(heights[index].altitude - clean.route[index].altitude) < 3)
        }
    }

    @Test func theTrailOnlyChangesAtItsEnd() throws {
        let all = events(loop.recording())
        var recorder = try #require(RunRecorder(all.prefix(500)))
        let before = recorder.trail
        #expect(before.count > 2)
        for event in all[500..<900] { recorder.apply(event) }
        #expect(Array(recorder.trail.prefix(before.count - 1)) == Array(before.dropLast()))
        for (piece, next) in zip(recorder.trail, recorder.trail.dropFirst()) { #expect(piece.last == next.first) }
    }
}

@Suite struct RecordingShelfTests {
    private let shelf = RecordingShelf(
        folder: FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)")
    )

    private func file(_ id: UUID) -> URL { shelf.folder.appendingPathComponent("\(id.uuidString).jsonl") }

    @Test func readsBackTheSameRun() throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        let all = events(loop.recording(), barometer: true), id = UUID()
        let journal = try shelf.journal(id)
        for event in all { journal.add(event) }
        #expect(journal.isSaved)
        let saved = try #require(shelf.item(id)?.recorder), live = try #require(RunRecorder(all))
        #expect(saved.recording() == live.recording())
        #expect(saved.trail == live.trail && saved.climb == live.climb)
    }

    /// Stops at any event, or in the middle of writing one, and goes on later.
    @Test func goesOnAfterACrash() throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        let recording = loop.recording(), all = events(recording), id = UUID()
        var journal: RecordingJournal? = try shelf.journal(id)
        for event in all.prefix(400) { journal?.add(event) }
        journal = nil
        let handle = try FileHandle(forUpdating: file(id))
        try handle.truncate(atOffset: handle.seekToEnd() - 20)
        try handle.close()

        let stopped = try #require(shelf.item(id)?.recorder)
        #expect(stopped.state == .recording && stopped.lastTime == 397)
        #expect(shelf.items().map(\.id) == [id])
        let again = try shelf.journal(id)
        for event in stopped.events(resumingAt: recording.startedAt + 700) { again.add(event) }
        for event in all where { if case .location(let point) = event { point.time > 700 } else { false } }() { again.add(event) }
        again.add(.finished(time: recording.elapsed))

        let whole = try #require(shelf.item(id)?.recorder)
        #expect(whole.recording().pauses == [Span(start: 397, end: 700)])
        #expect(isClose(whole.time(at: .distantFuture), recording.elapsed - 303, within: 0.01))
        // The 303 s in between were never measured.
        let missing = 303.0 * 3 - (700 - 500) * 0.5
        #expect(isClose(whole.distance, 3500 - missing, within: 25))
    }

    @Test func aPausedRunStaysPaused() throws {
        var recorder = RunRecorder(.run, startedAt: Date(timeIntervalSince1970: 0))
        recorder.apply(.paused(time: 50))
        #expect(recorder.events(resumingAt: Date(timeIntervalSince1970: 90)) == [.resumed(time: 90)])
        recorder.apply(.finished(time: 60))
        #expect(recorder.events(resumingAt: .now).isEmpty)
        #expect(recorder.time(at: .now) == 50)
    }

    @Test func skipsFilesThatAreNotRuns() throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        #expect(shelf.items().isEmpty)
        try FileManager.default.createDirectory(at: shelf.folder, withIntermediateDirectories: true)
        try Data("hello\n".utf8).write(to: file(UUID()))
        try Data().write(to: shelf.folder.appendingPathComponent("notes.txt"))
        #expect(shelf.items().isEmpty)
    }

    @Test func rememberingHealthSurvivesTheFinish() throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        let id = UUID(), workout = UUID()
        let journal = try shelf.journal(id)
        for event in events(loop.recording()) + [.savedToHealth(workout)] { journal.add(event) }
        #expect(shelf.item(id)?.recorder.healthID == workout)
        try shelf.remove(id)
        #expect(shelf.items().isEmpty)
    }
}

@Suite struct RunPageTests {
    private func run(_ hours: Double, recordedID: UUID? = nil, id: UUID = UUID()) -> HealthRun {
        HealthRun(
            id: id, activity: .run, startedAt: Date(timeIntervalSince1970: hours * 3600), time: 60, distance: 1,
            weather: nil, recordedID: recordedID
        )
    }

    @Test func mixesInTheAppsOwnRuns() {
        let health = [run(9), run(7), run(5)], new = run(10), between = run(6), old = run(2)
        let own = [old, between, new]
        // More may follow, so the old one waits for its page.
        #expect(HealthRun.page(health, adding: own, before: nil, limit: 3) == [new, health[0], health[1], between, health[2]])
        #expect(HealthRun.page(health, adding: own, before: nil, limit: 50).last == old)
        #expect(HealthRun.page([run(4)], adding: own, before: health[2].startedAt, limit: 3).map(\.startedAt).last == old.startedAt)
        #expect(HealthRun.page([], adding: own, before: nil, limit: 50) == [new, between, old])
    }

    @Test func aRunHalfwayIntoHealthShowsOnce() {
        let own = run(3)
        let page = HealthRun.page([run(3, recordedID: own.id), run(1, recordedID: UUID())], adding: [own], before: nil, limit: 50)
        #expect(page.count == 2 && page.first == own)
    }
}
