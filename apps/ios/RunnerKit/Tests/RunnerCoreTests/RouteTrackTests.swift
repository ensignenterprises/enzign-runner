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

    /// Out and back through a tunnel: GPS returns right where it was lost.
    @Test func aGapThatEndsWhereItBeganIsStillAGap() throws {
        var recording = SyntheticRun(legs: [.init(meters: 3000, grade: 0, speed: 3)]).recording()
        for index in recording.route.indices {
            // North for 1300 m, then back south.
            let north = 3 * recording.route[index].time
            recording.route[index].latitude = 30 + (north <= 1300 ? north : 2600 - north) / 111_195
        }
        recording.route.removeAll { $0.time > 1000.0 / 3 && $0.time < 1590.0 / 3 }
        let track = try #require(draw(recording))
        #expect(track.lines.count == 2)
        #expect(track.place(at: 1300) == nil)
    }

    @Test func crossesThe180thMeridian() throws {
        var recording = SyntheticRun(legs: [.init(meters: 1000, grade: 0, speed: 3)]).recording()
        for index in recording.route.indices {
            let east = 179.998 + 3 * recording.route[index].time / 96_300
            recording.route[index].longitude = east > 180 ? east - 360 : east
            recording.route[index].latitude = 30
        }
        recording.route = recording.route.enumerated().filter { $0.offset % 10 == 0 }.map(\.element)
        let track = try #require(draw(recording))
        for distance in stride(from: 0.0, through: 980, by: 7) {
            #expect(abs(try #require(track.place(at: distance)).longitude) > 179.98)
        }
        #expect(VisitMap([(UUID(), track)]).lines().flatMap(\.places).allSatisfy { abs($0.longitude) > 179.98 })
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

    @Test func cutsALineIntoPiecesThatMeet() throws {
        let line = RouteTrack.simplified(try #require(draw(bend.recording())).lines[0])
        let pieces = RouteTrack.pieces(line, every: 200)
        #expect(pieces.count > 8 && pieces.count <= 15)
        #expect(pieces.allSatisfy { $0.count > 1 })
        for (a, b) in zip(pieces, pieces.dropFirst()) { #expect(a.last == b.first) }
        #expect(pieces[0] + pieces.dropFirst().flatMap { $0.dropFirst() } == line)
        #expect(RouteTrack.pieces(line, every: .infinity) == [line])
        #expect(RouteTrack.pieces([line[0]], every: 200).isEmpty)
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
        #expect(track.rests.allSatisfy(track.isAtTheTop))
    }

    @Test func aRestOnTheWayUpIsNotAtTheTop() throws {
        let recording = SyntheticRun(
            activity: .hike,
            legs: [.init(meters: 1000, grade: 0.12, speed: 1), .init(meters: 1000, grade: 0.12, speed: 1)],
            restAfterLeg: [0: 900]
        ).recording()
        let track = try #require(draw(recording))
        #expect(track.rests.count == 1 && !track.rests.contains(where: track.isAtTheTop))
    }

    @Test func aLateFirstPlaceIsNotTheStart() throws {
        var recording = bend.recording()
        recording.route.removeAll { $0.time < 8 }
        #expect(try #require(draw(recording)).start != nil)
        recording.route.removeAll { $0.time < 300 }
        #expect(try #require(draw(recording)).start == nil)
        // Without distances only the time can tell.
        recording.distance = []
        #expect(try #require(draw(recording)).start == nil)
        recording.route = bend.recording().route
        #expect(try #require(draw(recording)).start != nil)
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
        // Every piece is drawn with its shade, and none twice.
        let levels: [Int?] = [nil, 0, 1, 2, 3, 4]
        #expect(levels.map { shading.parts(at: $0).count }.reduce(0, +) == shading.pieces.count)
        #expect(shading.parts(at: 0) == shading.pieces.filter { $0.level == 0 }.map(\.places))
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

extension RunReplayTests {
    @Test func aRestShowsTheRest() throws {
        var recording = SyntheticRun(
            activity: .hike,
            legs: [.init(meters: 1500, grade: 0, speed: 1.2), .init(meters: 1500, grade: 0, speed: 1.2)],
            restAfterLeg: [0: 900]
        ).recording()
        let lunch = 1500 / 1.2
        for time in stride(from: lunch + 5, to: lunch + 895, by: 5) {
            recording.heartRate.append(HeartRateSample(time: time, bpm: 80))
        }
        let run = RunAnalysis(recording), track = try #require(RouteTrack(recording, run))
        let reading = try #require(RunReplay(track, run)).moment(at: lunch + 450).reading
        #expect(reading.speed < 0.05)
        #expect(abs((reading.heartRate ?? 0) - 80) < 1)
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

    /// A run up the street that turns right after 300 m, and one coming back.
    @Test func sideStreetsTouchTheStreetTheyLeave() throws {
        let main = try street()
        var turn = SyntheticRun(legs: [.init(meters: 600, grade: 0, speed: 3)]).recording()
        for index in turn.route.indices {
            let along = 3 * turn.route[index].time
            turn.route[index].latitude = 30 + min(along, 300) / 111_195
            turn.route[index].longitude = -40 + max(0, along - 300) / 96_300
        }
        var back = turn
        let places = turn.route.reversed()
        for (index, place) in places.enumerated() {
            back.route[index].latitude = place.latitude
            back.route[index].longitude = place.longitude
        }
        for side in [turn, back] {
            let track = try #require(draw(side))
            let branch = try #require(VisitMap([(UUID(), main), (UUID(), track)]).lines().last)
            #expect(branch.level == .once)
            let ends = try [branch.places.first, branch.places.last].map { place in
                let place = try #require(place)
                return try #require(main.nearest(latitude: place.latitude, longitude: place.longitude)).away
            }
            #expect(try #require(ends.min()) < 5)
            #expect(try #require(ends.max()) > 280)
        }
    }

    @Test func farNorthStreetsStayWhole() throws {
        func north(_ east: Double) throws -> RouteTrack {
            var run = SyntheticRun(legs: [.init(meters: 600, grade: 0, speed: 3)]).recording()
            for index in run.route.indices {
                run.route[index].latitude += 38
                run.route[index].longitude = 20 + east / (111_195 * cos(68 * .pi / 180))
            }
            return try #require(draw(run))
        }
        let map = VisitMap([(UUID(), try north(0)), (UUID(), try north(14))])
        #expect(map.lines().map(\.level) == [.few])
    }

    @Test func aTapFindsTheClosestStreet() throws {
        // Two runs on one street, and another street 200 m to the east.
        let runs = try [0.0, 1, 200].map { (id: UUID(), track: try street($0)) }
        let map = VisitMap(runs), lines = map.lines()
        let middle = try #require(runs[0].track.place(at: 300))
        func tap(east: Double, reach: Double) -> VisitMap.Spot? {
            map.spot(nearLatitude: middle.latitude, longitude: middle.longitude + east / 96_300, within: reach, on: lines)
        }
        let spot = try #require(tap(east: 60, reach: 80))
        #expect(spot.runs == [runs[0].id, runs[1].id])
        // On the street, not where the finger was.
        #expect(middle.meters(toLatitude: spot.latitude, longitude: spot.longitude) < 15)
        #expect(tap(east: 150, reach: 80)?.runs == [runs[2].id])
        #expect(tap(east: 60, reach: 40) == nil)
        #expect(map.spot(nearLatitude: -180, longitude: -180, within: 80, on: lines) == nil)
    }

    /// One run abroad doesn't turn the streets at home into dots.
    @Test func opensAroundTheFirstRun() throws {
        let home = try street(), abroad = try street(4_000_000)
        for (first, second) in [(home, abroad), (abroad, home)] {
            let map = VisitMap([(UUID(), first), (UUID(), second)]), lines = map.lines()
            let places = map.opening(of: lines)
            #expect(!places.isEmpty && places.count < lines.flatMap(\.places).count)
            #expect(try places.allSatisfy { place in
                try #require(first.nearest(latitude: place.latitude, longitude: place.longitude)).away < 5
            })
        }
    }

    /// Nobody waits for the map of an old filter.
    @Test func stopsWhenItsTaskIsCancelled() async throws {
        let runs = try (0..<3).map { (id: UUID(), track: try street(200 * Double($0))) }, map = VisitMap(runs)
        let middle = try #require(runs[0].track.place(at: 300))
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            #expect(map.lines().isEmpty)
            #expect(VisitMap(runs).runs(nearLatitude: middle.latitude, longitude: middle.longitude).isEmpty)
        }.value
    }

    @Test func nothingYetIsEmpty() {
        let map = VisitMap([])
        #expect(map.lines().isEmpty && map.ids.isEmpty && map.opening(of: []).isEmpty)
        #expect(map.runs(nearLatitude: 30, longitude: -40).isEmpty)
        #expect(map.spot(nearLatitude: 30, longitude: -40, within: 100, on: []) == nil)
    }

    private func length(_ lines: [VisitMap.Line]) -> Double {
        lines.reduce(0) { sum, line in
            sum + zip(line.places, line.places.dropFirst()).reduce(0) {
                $0 + $1.0.meters(toLatitude: $1.1.latitude, longitude: $1.1.longitude)
            }
        }
    }
}
