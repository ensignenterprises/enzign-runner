import Foundation
import Testing
@testable import RunnerCore

private let straight = SyntheticRun(legs: [.init(meters: 3000, grade: 0.02, speed: 3)])

private func replay(_ recording: RunRecording) throws -> RunReplay {
    let run = RunAnalysis(recording)
    let track = try #require(RouteTrack(recording, run))
    return try #require(RunReplay(track, run))
}

/// The angle between two directions, the short way around.
private func between(_ a: Double, _ b: Double) -> Double {
    let turn = abs(a - b).truncatingRemainder(dividingBy: 360)
    return min(turn, 360 - turn)
}

@Suite struct ChaseCameraTests {
    /// A moment at the start of the run, but heading another way.
    private func facing(_ heading: Double?, in replay: RunReplay) -> RunReplay.Moment {
        var moment = replay.moment(at: 0)
        moment.heading = heading
        return moment
    }

    @Test func startsBehindTheRunner() throws {
        let replay = try replay(straight.recording()), camera = ChaseCamera(replay)
        let start = try #require(replay.moment(at: 0).place)
        #expect(camera.latitude == start.latitude && camera.longitude == start.longitude)
        #expect(between(camera.heading, 0) < 1)
    }

    /// A hill is played as slowly as a whole run, so it is seen from as close,
    /// however long the run around it was.
    @Test func seesAShortPartFromCloseBy() throws {
        let replay = try replay(CourseRun(course: .loop.laps(4)).recording())
        #expect(abs(ChaseCamera(replay).meters - 4 * SyntheticCourse.loop.length / 6) < 10)
        #expect(ChaseCamera(replay, over: 400).meters == 600)
    }

    @Test func turnsTheShortWayAroundNorth() throws {
        let replay = try replay(straight.recording())
        var camera = ChaseCamera(replay)
        camera.jump(to: facing(350, in: replay))
        for _ in 0..<300 {
            let before = camera.heading
            camera.follow(facing(10, in: replay), seconds: 1.0 / 60)
            #expect(camera.heading >= 350 || camera.heading <= 10.01)
            #expect((0..<360).contains(camera.heading))
            #expect(between(before, camera.heading) < 2)
        }
        #expect(between(camera.heading, 10) < 0.1)
    }

    @Test func limitsHowFastItTurns() throws {
        let replay = try replay(straight.recording())
        var camera = ChaseCamera(replay)
        camera.jump(to: facing(0, in: replay))
        for _ in 0..<60 {
            let before = camera.heading
            camera.follow(facing(170, in: replay), seconds: 1.0 / 60)
            #expect(between(before, camera.heading) <= ChaseCamera.fastestTurn / 60 + 0.001)
        }
        #expect(camera.heading > 80 && camera.heading < 91)
        // Standing still has no direction, so it keeps the last one.
        let before = camera.heading
        camera.follow(facing(nil, in: replay), seconds: 1)
        #expect(camera.heading == before)
    }

    @Test func waitsInAGapAndThenGlides() throws {
        var recording = straight.recording()
        recording.route.removeAll { $0.time > 300 && $0.time < 500 }
        let replay = try replay(recording)
        var camera = ChaseCamera(replay)
        camera.jump(to: replay.moment(at: 290))
        let waiting = camera.latitude
        camera.follow(replay.moment(at: 400), seconds: 1.0 / 60)
        #expect(camera.latitude == waiting)

        let back = replay.moment(at: 520), place = try #require(back.place)
        camera.follow(back, seconds: 1.0 / 60)
        #expect(place.meters(toLatitude: camera.latitude, longitude: camera.longitude) > 500)
        for _ in 0..<120 { camera.follow(back, seconds: 1.0 / 60) }
        #expect(camera.latitude == place.latitude)
    }

    @Test func goesBackToTheFirstPlaceWhenGPSWasLate() throws {
        var recording = straight.recording()
        recording.route.removeAll { $0.time < 300 }
        let replay = try replay(recording), start = ChaseCamera(replay)
        var camera = start
        camera.jump(to: replay.moment(at: replay.duration))
        #expect(camera != start)
        camera.jump(to: replay.moment(at: 0))
        #expect(replay.moment(at: 0).place == nil && camera == start)
    }
}

@Suite struct ReplayClockTests {
    @Test func playsAWholeRunInTwentySeconds() throws {
        let replay = try replay(straight.recording())
        #expect(abs(replay.time(after: 10, from: 0, speed: 1) - replay.duration / 2) < 0.001)
        #expect(replay.time(after: 10, from: 0, speed: 2) == replay.duration)
        #expect(replay.time(after: 60, from: 5, speed: 4) == replay.duration)
    }

    @Test func speaksTimeAndDistance() throws {
        let moment = try replay(straight.recording()).moment(at: 65)
        #expect(moment.spoken(RunFormat(units: .kilometers)) == "1 minute 5 seconds, 0.20 kilometers")
        let format = RunFormat(units: .miles)
        #expect(format.spokenDuration(0) == "0 seconds")
        #expect(format.spokenDuration(7201) == "2 hours 1 second")
        #expect(format.spokenDistance(1609.344) == "1.00 miles")
    }
}

@Suite struct ElevationStripTests {
    @Test func climbsFromBottomToTop() throws {
        let strip = try #require(ElevationStrip(RunAnalysis(straight.recording())))
        let line = try #require(strip.lines.first)
        #expect(strip.lines.count == 1 && line.count > 100)
        #expect(line.first == .init(x: 0, y: 1))
        #expect(abs((line.last?.x ?? 0) - 1) < 0.001 && line.last?.y == 0)
        #expect(zip(line, line.dropFirst()).allSatisfy { $0.x < $1.x && $0.y >= $1.y })
    }

    @Test func leavesOutWhatWasNotMeasured() throws {
        var recording = straight.recording()
        for index in recording.route.indices where (400...450).contains(recording.route[index].time) {
            recording.route[index].altitudeAccuracy = -1
        }
        #expect(try #require(ElevationStrip(RunAnalysis(recording))).lines.count == 2)
        for index in recording.route.indices { recording.route[index].altitudeAccuracy = -1 }
        #expect(ElevationStrip(RunAnalysis(recording)) == nil)
    }

    @Test func showsOnlyOneHill() throws {
        let run = RunAnalysis(straight.recording()), middle = run.total.time / 2
        let line = try #require(ElevationStrip(run, from: middle, to: middle + 200)?.lines.first)
        // It fills the whole width and height again.
        #expect(line.first?.y == 1 && line.last?.y == 0)
        #expect((line.first?.x ?? 1) < 0.05 && (line.last?.x ?? 0) > 0.95 && line.allSatisfy { 0...1 ~= $0.x })
        #expect(ElevationStrip(run, from: middle, to: middle) == nil)
    }
}

@Suite struct HiddenEndsTests {
    private let key = PrivacyKey(value: 5)

    @Test func hidesWhatASharedPictureHides() throws {
        let recording = SyntheticRun(
            legs: [.init(meters: 8000, grade: 0, speed: 3)], turn: 360 / (8000 / 3)
        ).recording()
        let run = RunAnalysis(recording)
        let whole = try #require(RouteTrack(recording, run))
        let hidden = try #require(RouteTrack(recording, run, hidingEndsWith: key))
        #expect(hidden.lines.map(\.count) == RouteShape.visible(recording, key: key).map(\.count))
        let start = whole.lines[0][0]
        #expect(hidden.lines.joined().allSatisfy {
            $0.meters(toLatitude: start.latitude, longitude: start.longitude) >= 200
        })
        // What is left keeps its distance, so the charts still point at the right place.
        #expect(whole.start == start && hidden.start == nil)
        #expect(hidden.place(at: 0) == nil && hidden.place(at: 8000) == nil)
        #expect(hidden.place(at: 4000) == whole.place(at: 4000))
    }

    @Test func aShortRunIsHiddenCompletely() {
        let recording = SyntheticRun(legs: [.init(meters: 300, grade: 0, speed: 3)]).recording()
        #expect(RouteTrack(recording, RunAnalysis(recording), hidingEndsWith: key) == nil)
    }
}
