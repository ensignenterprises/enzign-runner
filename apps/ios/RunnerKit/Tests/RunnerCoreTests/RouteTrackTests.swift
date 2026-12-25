import Foundation
import Testing
@testable import RunnerCore

/// Turns one degree every 9 seconds, so places are easy to tell apart.
private let bend = SyntheticRun(legs: [
    .init(meters: 1000, grade: 0, speed: 3),
    .init(meters: 1000, grade: 0.05, speed: 2),
    .init(meters: 1000, grade: -0.05, speed: 4),
], turn: 0.11)

private func draw(_ recording: RunRecording) -> RouteTrack? { RouteTrack(recording, RunAnalysis(recording)) }

@Suite struct RouteTrackTests {
    @Test func findsThePlaceForADistance() throws {
        let recording = bend.recording()
        let track = try #require(draw(recording))
        #expect(track.lines.count == 1)
        for index in stride(from: 0, to: recording.route.count, by: 97) {
            let point = recording.route[index]
            let distance = recording.distance[..<index].reduce(0) { $0 + $1.amount }
            let place = try #require(track.place(at: distance))
            #expect(place.meters(toLatitude: point.latitude, longitude: point.longitude) < 3)
        }
        #expect(track.place(at: 3200) == nil)
    }

    @Test func findsTheDistanceForATap() throws {
        let track = try #require(draw(bend.recording()))
        let place = try #require(track.place(at: 1700))
        // The route heads almost east here, so 20 m north is beside it.
        let tap = try #require(track.nearest(latitude: place.latitude + 20 / 111_195, longitude: place.longitude))
        #expect(abs(tap.place.distance - 1700) < 25)
        #expect(tap.away > 18 && tap.away <= 20.1)
    }

    @Test func aPauseStartsANewLine() throws {
        var run = bend
        run.pauseAfterLeg = [0: 300]
        let track = try #require(draw(run.recording()))
        #expect(track.lines.count == 2)
        #expect(abs((track.lines[0].last?.distance ?? 0) - 1000) < 5)
        #expect(track.place(at: 1000) != nil)
    }

    @Test func aGapHasNoPlaces() throws {
        var recording = bend.recording()
        recording.route.removeAll { $0.time > 400 && $0.time < 500 }
        let track = try #require(draw(recording))
        #expect(track.lines.count == 2)
        // 200 m into the second leg, and 200 m of it are missing.
        let middle = recording.distance.filter { $0.span.end <= 450 }.reduce(0) { $0 + $1.amount }
        #expect(track.place(at: middle) == nil)
        #expect(track.place(at: middle - 150) != nil && track.place(at: middle + 150) != nil)
    }

    @Test func pointsFarApartStillMakeALine() throws {
        var recording = bend.recording()
        recording.route = recording.route.enumerated().filter { $0.offset % 40 == 0 }.map(\.element)
        #expect(try #require(draw(recording)).lines.count == 1)
    }

    @Test func cutsOutAPart() throws {
        var run = bend
        run.pauseAfterLeg = [0: 300]
        let track = try #require(draw(run.recording()))
        let part = track.part(from: 800, to: 1300)
        #expect(part.count == 2)
        #expect(abs((part.first?.first?.distance ?? 0) - 800) < 0.01)
        #expect(abs((part.last?.last?.distance ?? 0) - 1300) < 0.01)
        #expect(track.part(from: 0, to: .infinity) == track.lines)
        #expect(track.part(from: 500, to: 500).isEmpty)
    }

    @Test func thinsALineWithoutMovingIt() throws {
        let line = try #require(draw(bend.recording())).lines[0]
        let thin = RouteTrack.simplified(line)
        #expect(thin.count < line.count / 10)
        #expect(thin.first == line.first && thin.last == line.last)
        for place in line {
            let away = zip(thin, thin.dropFirst()).map { a, b in
                a.moved(a.share(towards: b, nearestTo: (place.latitude, place.longitude)), towards: b)
                    .meters(toLatitude: place.latitude, longitude: place.longitude)
            }.min()
            #expect(try #require(away) <= 3.01)
        }
    }

    @Test func marksRestsAndTheTopOfAHike() throws {
        let recording = SyntheticRun(
            activity: .hike,
            legs: [.init(meters: 2000, grade: 0.12, speed: 1), .init(meters: 2000, grade: -0.12, speed: 1.2)],
            restAfterLeg: [0: 900], turn: 0.05
        ).recording()
        let track = try #require(draw(recording))
        #expect(track.rests.count == 1)
        #expect(abs((track.rests.first?.seconds ?? 0) - 900) < 5)
        #expect(abs((track.rests.first?.place.distance ?? 0) - 2000) < 5)
        #expect(abs((track.highest?.distance ?? 0) - 2000) < 30)
    }

    @Test func indoorRunsHaveNoTrack() {
        var recording = bend.recording()
        recording.route = []
        #expect(draw(recording) == nil)
    }
}

@Suite struct RouteShadingTests {
    @Test func shadesByPace() throws {
        let recording = bend.recording(), run = RunAnalysis(recording)
        let track = try #require(RouteTrack(recording, run))
        let shading = try #require(RouteShading(track, points: run.points, by: \.speed))
        #expect(abs(shading.low - 2) < 0.1 && abs(shading.high - 4) < 0.1)
        for (distance, level) in [(500.0, 2), (1500, 0), (2500, 4)] {
            let piece = shading.pieces.first { ($0.places.last?.distance ?? 0) > distance }
            #expect(piece?.level == level)
        }
        // The pieces meet, so the line has no holes.
        for (a, b) in zip(shading.pieces, shading.pieces.dropFirst()) {
            #expect(a.places.last?.distance == b.places.first?.distance)
        }
        #expect(shading.pieces.last?.places.last == track.lines[0].last)
    }

    @Test func aStraightRoadKeepsItsPaceChanges() throws {
        var straight = bend
        straight.turn = 0
        let recording = straight.recording(), run = RunAnalysis(recording)
        let track = try #require(RouteTrack(recording, run))
        let shading = try #require(RouteShading(track, points: run.points, by: \.speed))
        #expect(Set(shading.pieces.compactMap(\.level)).isSuperset(of: [0, 2, 4]))
    }

    @Test func missingReadingsHaveNoShade() throws {
        var recording = bend.recording()
        recording.heartRate.removeAll { $0.time > 300 && $0.time < 700 }
        let run = RunAnalysis(recording)
        let track = try #require(RouteTrack(recording, run))
        let shading = try #require(RouteShading(track, points: run.points, by: \.heartRate))
        #expect(shading.pieces.contains { $0.level == nil })
        recording.heartRate = []
        let none = RunAnalysis(recording)
        #expect(RouteShading(track, points: none.points, by: \.heartRate) == nil)
    }
}

@Suite struct RunReplayTests {
    @Test func movesThroughTheRun() throws {
        let recording = bend.recording(), run = RunAnalysis(recording)
        let track = try #require(RouteTrack(recording, run)), replay = try #require(RunReplay(track, run))
        #expect(replay.moment(at: -5).distance == 0)
        #expect(abs(replay.moment(at: .infinity).distance - 3000) < 0.01)
        // A minute into the climb.
        let moment = replay.moment(at: 1000.0 / 3 + 60)
        #expect(abs(moment.distance - 1120) < 3)
        #expect(abs(moment.reading.speed - 2) < 0.1)
        #expect(abs(replay.time(at: moment.distance) - moment.time) < 1)
        let point = try #require(recording.route.min { abs($0.time - moment.time) < abs($1.time - moment.time) })
        #expect(try #require(moment.place).meters(toLatitude: point.latitude, longitude: point.longitude) < 3)
        // The direction turns 0.11 degrees a second from north.
        #expect(abs(try #require(moment.heading) - moment.time * 0.11) < 3)
    }

    @Test func skipsPausesAndHidesInGaps() throws {
        var run = bend
        run.pauseAfterLeg = [0: 600]
        var recording = run.recording()
        let climb = 1000.0 / 3 + 600
        recording.route.removeAll { $0.time > climb + 100 && $0.time < climb + 200 }
        let analysis = RunAnalysis(recording)
        let track = try #require(RouteTrack(recording, analysis))
        let replay = try #require(RunReplay(track, analysis))
        #expect(abs(replay.duration - (recording.elapsed - 600)) < 0.01)
        #expect(replay.moment(at: 1000.0 / 3 + 50).place != nil)
        let hidden = replay.moment(at: 1000.0 / 3 + 150)
        #expect(hidden.place == nil && hidden.heading == nil)
        #expect(abs(hidden.distance - 1300) < 5)
    }
}

@Suite struct VisitMapTests {
    /// The same street with a few meters of GPS error, or a parallel one.
    private func street(_ seed: Double = 0, meters: Double = 600, turn: Double = 0) throws -> RouteTrack {
        var run = SyntheticRun(legs: [.init(meters: meters, grade: 0, speed: 3)], turn: turn).recording()
        for index in run.route.indices {
            run.route[index].longitude += (seed + 4 * sin(Double(index) / 9 + seed)) / 96_300
        }
        return try #require(draw(run))
    }

    @Test func countsEachRunOnce() throws {
        let runs = try (0..<5).map { (id: UUID(), track: try street(Double($0))) }
        let map = VisitMap(runs)
        let middle = try #require(runs[0].track.place(at: 300))
        #expect(map.runs(nearLatitude: middle.latitude, longitude: middle.longitude) == runs.map(\.id))
        #expect(map.runs(nearLatitude: middle.latitude, longitude: middle.longitude + 100 / 96_300).isEmpty)
        // One street is one line, not five.
        #expect(map.lines().allSatisfy { $0.level == .often })
        #expect(length(map.lines()) < 700)
    }

    @Test func tellsStreetsApart() throws {
        let near = try street(), far = try street(200)
        let map = VisitMap([(UUID(), near), (UUID(), near), (UUID(), far)])
        #expect(Set(map.lines().map(\.level)) == [.once, .few])
        #expect(abs(length(map.lines()) - 1200) < 60)
    }

    @Test func aBranchReachesTheStreetItLeaves() throws {
        let map = VisitMap([(UUID(), try street()), (UUID(), try street(turn: 0.4))])
        let branch = try #require(map.lines().last)
        #expect(branch.level == .once)
        let start = try #require(branch.places.first)
        #expect(try #require(try street().nearest(latitude: start.latitude, longitude: start.longitude)).away < 45)
    }

    @Test func nothingYetIsEmpty() {
        #expect(VisitMap([]).lines().isEmpty)
        #expect(VisitMap([]).runs(nearLatitude: 30, longitude: -40).isEmpty)
    }

    private func length(_ lines: [VisitMap.Line]) -> Double {
        lines.reduce(0) { sum, line in
            sum + zip(line.places, line.places.dropFirst()).reduce(0) {
                $0 + $1.0.meters(toLatitude: $1.1.latitude, longitude: $1.1.longitude)
            }
        }
    }
}
