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

    /// Steps are longer than 10 s apart for all of these.
    @Test(arguments: [(1.0, 15.0), (1, 25), (0.7, 20)]) func aSlowWalkKeepsItsPace(speed: Double, accuracy: Double) throws {
        var walk = SyntheticRun(activity: .hike, legs: [
            .init(meters: 600, grade: 0, speed: speed), .init(meters: 100, grade: 0, speed: speed),
        ]).recording()
        for index in walk.route.indices { walk.route[index].accuracy = accuracy }
        var recorder = RunRecorder(.hike, startedAt: walk.startedAt), missing = 0, wrong = 0
        for point in walk.route {
            recorder.apply(.location(point))
            guard point.time > 60 else { continue }
            guard let now = recorder.speed(at: walk.startedAt + point.time) else { missing += 1; continue }
            if abs(now - speed) > 0.1 { wrong += 1 }
        }
        #expect(missing == 0 && wrong == 0)
        // Stops for a rest.
        var rest = try #require(walk.route.last)
        for _ in 0..<40 {
            rest.time += 1
            recorder.apply(.location(rest))
        }
        #expect(recorder.speed(at: walk.startedAt + rest.time) == nil)
    }

    @Test func anOldPositionAfterAPauseAddsNothing() {
        var recorder = RunRecorder(.run, startedAt: Date(timeIntervalSince1970: 0))
        func point(_ time: Double, _ north: Double) -> Event {
            .location(RoutePoint(
                time: time, latitude: 30 + north / 111_195, longitude: -40, altitude: 0, accuracy: 5, altitudeAccuracy: -1
            ))
        }
        for second in 0...100 { recorder.apply(point(Double(second), Double(second) * 3)) }
        for event in recorder.events(resumingAt: Date(timeIntervalSince1970: 700)) { recorder.apply(event) }
        // The phone first hands out a position from the middle of the pause.
        recorder.apply(point(400, 1200))
        for second in 701...800 { recorder.apply(point(Double(second), 2100 + Double(second - 700) * 3)) }
        recorder.apply(.finished(time: 800))
        #expect(isClose(recorder.distance, 597, within: 1))
    }

    @Test func aClockSetBackDuringACrashLosesNothing() throws {
        let all = events(loop.recording()).prefix(901)
        var recorder = try #require(RunRecorder(all))
        let distance = recorder.distance, stopped = recorder.lastTime, start = recorder.startedAt
        // The clock says that the run is only 5 minutes old.
        let wrong = start + 300, correction = recorder.clockCorrection(at: wrong)
        #expect(start + stopped == wrong + correction)
        for event in recorder.events(resumingAt: wrong + correction) { recorder.apply(event) }
        for second in 1...100 {
            recorder.apply(.location(RoutePoint(
                time: 300 + Double(second) + correction, latitude: 31 + Double(second) * 3 / 111_195, longitude: -40,
                altitude: 0, accuracy: 5, altitudeAccuracy: -1
            )))
        }
        #expect(isClose(recorder.distance, distance + 297, within: 12))
        #expect(isClose(recorder.measuredTime, stopped + 100, within: 0.01))
        #expect(recorder.clockCorrection(at: start + 5000) == 0)
    }

    @Test func aCrashedRunShowsWhatWasMeasured() throws {
        let recorder = try #require(RunRecorder(events(loop.recording()).prefix(601)))
        #expect(recorder.state == .recording && isClose(recorder.measuredTime, 599, within: 1))
    }

    @Test func aPauseLeavesAHoleInTheOutline() throws {
        var recording = loop.recording()
        // Taxi to the finish: the last position comes right as the pause ends.
        recording.pauses = [Span(start: 500, end: recording.elapsed)]
        let shape = try #require(RouteShape.whole(recording))
        #expect(shape.lines.count == 1)
        for (a, b) in zip(shape.lines[0], shape.lines[0].dropFirst()) { #expect(hypot(a.x - b.x, a.y - b.y) < 0.2) }
        recording.pauses = [Span(start: 500, end: 700)]
        #expect(try #require(RouteShape.whole(recording)).lines.count == 2)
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
        #expect(shelf.interrupted()?.id == id && shelf.finished().isEmpty)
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
        #expect(shelf.finished().isEmpty && shelf.interrupted() == nil)
        try FileManager.default.createDirectory(at: shelf.folder, withIntermediateDirectories: true)
        try Data("hello\n".utf8).write(to: file(UUID()))
        try Data().write(to: shelf.folder.appendingPathComponent("notes.txt"))
        #expect(shelf.finished().isEmpty && shelf.interrupted() == nil)
    }

    private func add(_ events: [Event]) throws -> UUID {
        let id = UUID(), journal = try shelf.journal(id)
        for event in events { journal.add(event) }
        return id
    }

    @Test func removesARun() throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        let id = try add(events(loop.recording()))
        #expect(shelf.finished().map(\.id) == [id])
        try shelf.remove(id)
        #expect(shelf.finished().isEmpty && shelf.interrupted() == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: shelf.folder.path).isEmpty)
    }

    @Test func theSummarySaysTheSameAsTheRun() throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        let id = try add(events(loop.recording())), first = shelf.finished()
        let recorder = try #require(shelf.item(id)?.recorder)
        #expect(first == shelf.finished() && first.count == 1)
        #expect(first[0].distance == recorder.distance && first[0].time == recorder.measuredTime)
        #expect(first[0].recordedID == id)
    }

    @Test func aFullDiskLosesNothing() throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        let all = events(loop.recording()), id = UUID(), journal = try shelf.journal(id)
        for event in all.prefix(300) { journal.add(event) }
        journal.isDiskFull = true
        for event in all[300...] { journal.add(event) }
        #expect(!journal.isSaved)
        #expect(throws: (any Error).self) { try journal.sync() }
        #expect(shelf.finished().isEmpty)
        // Someone deletes a video and tries again.
        journal.isDiskFull = false
        try journal.sync()
        #expect(journal.isSaved)
        #expect(try #require(shelf.item(id)?.recorder).recording() == RunRecorder(all)?.recording())
    }

    @Test func aBrokenReadingDoesNotStopTheRest() throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        var recording = loop.recording()
        recording.route[50].altitude = .nan
        let id = try add([.started(.run, at: .now), .height(.infinity, session: 0, time: 1)] + events(recording).dropFirst())
        let recorder = try #require(shelf.item(id)?.recorder)
        #expect(recorder.state == .finished && isClose(recorder.distance, 3500, within: 15))
    }

    /// Health can fail at any time. The run stays until it works, and goes once.
    @Test func handsEachRunOverOnce() async throws {
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        let good = try add(events(loop.recording())), bad = try add(events(loop.recording()))
        let cut = try add(Array(events(loop.recording()).dropLast()))
        var saved: [UUID] = []
        let problems = await shelf.handOver { recording, id in
            #expect(recording.route.count > 1000)
            if id == bad { throw RecordingJournal.Failure.notWritten }
            saved.append(id)
        }
        #expect(problems.count == 1 && saved == [good])
        #expect(shelf.finished().map(\.id) == [bad])
        #expect(await shelf.handOver { _, id in saved.append(id) }.isEmpty)
        #expect(saved == [good, bad] && shelf.finished().isEmpty)
        #expect(await shelf.handOver { _, id in saved.append(id) }.isEmpty)
        #expect(saved.count == 2)
        #expect(shelf.interrupted()?.id == cut)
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
