import Foundation
import Testing
@testable import RunnerCore

private let loop = SyntheticCourse.loop

private struct Raced {
    let race: Race
    let replay: RunReplay
    let track: RouteTrack
}

/// Races some runs against the first one.
private func race(_ first: CourseRun, _ others: [CourseRun], onHill: Bool = false) throws -> Raced {
    let recording = first.recording(), run = RunAnalysis(recording)
    let track = try #require(RouteTrack(recording, run))
    let own = try #require(RunTrace(track, run))
    var line: HillLine?
    if onHill {
        let climb = try #require(own.climbs.first)
        line = HillLine(climb, of: own)
    }
    func attempt(_ trace: RunTrace, _ number: Int) throws -> Attempt {
        let listed = HealthRun(id: UUID(), activity: .run, startedAt: Date(timeIntervalSince1970: Double(number)), time: 0, distance: 0, weather: nil)
        guard let line else { return Attempt(listed, time: trace.points.last?.time ?? 0, heartRate: nil, start: 0, end: trace.total) }
        let crossing = try #require(line.crossings(in: trace).first)
        return Attempt(listed, time: crossing.time, heartRate: nil, start: crossing.start, end: crossing.end)
    }
    let rivals = try others.enumerated().map { index, other in
        let trace = try #require(other.trace())
        return (try attempt(trace, index), trace)
    }
    let part = onHill ? try attempt(own, 9) : nil
    return Raced(
        race: try #require(Race(run, on: track, during: part, against: rivals)), replay: try #require(RunReplay(track, run)), track: track
    )
}

extension Raced {
    func positions(at time: Double) -> [Race.Position] { race.positions(at: replay.moment(at: time), on: track) }
}

@Suite struct RaceTests {
    /// The gap is known, because both go at a known speed.
    @Test(arguments: [GPSError.none, .drifting(5), .drifting(7)]) func showsTheGapAtEachPlace(error: GPSError) throws {
        let own = CourseRun(course: loop, error: error, seed: 1)
        // Another device measures 4% more, and pace changes along the way.
        let other = CourseRun(course: loop, speed: 2.85, pacing: { 1 + 0.08 * sin($0 / 500) }, error: error, stretch: 1.04, seed: 2)
        let raced = try race(own, [other])
        for meters in stride(from: 300.0, to: 4500, by: 300) {
            let clock = own.time(from: 0, to: meters), truth = other.time(from: 0, to: meters) - clock
            let position = raced.positions(at: clock)[0]
            #expect(abs(try #require(position.gap) - truth) < 8, "\(meters): \(position.gap ?? 0), \(truth)")
        }
        // At the finish it is the difference between their times.
        let end = raced.positions(at: raced.race.end)[0]
        #expect(abs(try #require(end.gap) - (other.time(from: 0, to: loop.length) - own.time(from: 0, to: loop.length))) < 8)
    }

    @Test func aRivalIsWhereItWas() throws {
        let own = CourseRun(course: loop), other = CourseRun(course: loop, speed: 3.3)
        let raced = try race(own, [other])
        #expect(raced.race.start == 0 && raced.race.end == raced.replay.duration)
        let first = raced.positions(at: 0)[0]
        #expect(first.place != nil && first.gap == 0)
        let clock = other.time(from: 0, to: 2000), place = try #require(raced.positions(at: clock)[0].place), truth = loop.place(at: 2000)
        #expect(hypot((place.latitude - 30) * 111_195 - truth.north, (place.longitude + 40) * 111_195 * cos(30 * .pi / 180) - truth.east) < 15)
        // Someone who is done waits at the finish.
        let done = try #require(raced.positions(at: raced.race.end)[0].place)
        #expect(abs(done.distance - loop.length) < 25)
        #expect(try #require(raced.positions(at: raced.race.end)[0].gap) < -60)
    }

    @Test func anotherStartDoesntMatter() throws {
        let own = CourseRun(course: loop), other = CourseRun(course: loop, speed: 2.9, startsAt: 60, endsAt: 60)
        let raced = try race(own, [other])
        let clock = own.time(from: 0, to: 2500), truth = other.time(from: 60, to: 2500) - clock
        #expect(abs(try #require(raced.positions(at: clock)[0].gap) - truth) < 3)
    }

    @Test func noGapWhereSomeoneLeftTheRoute() throws {
        let around = SyntheticCourse(corners: [
            (0, 0), (0, 700), (300, 900), (500, 900), (500, 1050), (700, 1050), (700, 900), (900, 900), (1300, 700), (1300, 100),
            (1000, -200), (400, -200), (0, 0),
        ])
        let own = CourseRun(course: loop), raced = try race(own, [CourseRun(course: around), CourseRun(course: loop, gap: (1200, 1500))])
        func gaps(_ meters: Double) -> [Double?] { raced.positions(at: own.time(from: 0, to: meters)).map(\.gap) }
        #expect(gaps(800).allSatisfy { $0 != nil } && gaps(3000).allSatisfy { $0 != nil })
        // The detour leaves the loop after 1261 m and is back at 1461 m.
        #expect(gaps(1360) == [nil, nil])
        let position = raced.positions(at: CourseRun(course: around).time(from: 0, to: 1500))[0]
        #expect(position.place == nil)
    }

    @Test func aPauseStopsTheClock() throws {
        let own = CourseRun(course: loop), raced = try race(own, [CourseRun(course: loop, pause: (2000, 300))])
        #expect(abs(try #require(raced.positions(at: own.time(from: 0, to: 3000))[0].gap)) < 3)
    }

    /// The clock ran on, so the time is lost right there and nowhere else.
    @Test(arguments: [50.0, 400]) func aRestCountsWhereItWas(seconds: Double) throws {
        let own = CourseRun(course: loop), raced = try race(own, [CourseRun(course: loop, rest: (2000, seconds))])
        func gap(_ meters: Double) throws -> Double { try #require(raced.positions(at: own.time(from: 0, to: meters))[0].gap) }
        let before = try [1900.0, 1940, 1960, 1975].map(gap), after = try [2025.0, 2040, 2060, 2100].map(gap)
        #expect(before.allSatisfy { abs($0) < 4 } && after.allSatisfy { abs($0 - seconds) < 4 }, "\(before), \(after)")
        // Its ring stands still too.
        let places = [0.2, 0.5, 0.8].compactMap { raced.positions(at: own.time(from: 0, to: 2000) + $0 * seconds)[0].place?.distance }
        #expect(places.count == 3 && places.allSatisfy { abs($0 - 2000) <= 20 }, "\(places)")
    }

    @Test func aHiddenPartHidesRivalsToo() throws {
        let own = CourseRun(course: loop), recording = own.recording(), run = RunAnalysis(recording)
        let raced = try race(own, [CourseRun(course: loop, speed: 2.9)])
        let hidden = try #require(RouteTrack(recording, run, hidingEndsWith: PrivacyKey(value: 7)))
        #expect(raced.race.positions(at: raced.replay.moment(at: 10), on: hidden)[0].place == nil)
        #expect(raced.race.positions(at: raced.replay.moment(at: 800), on: hidden)[0].place != nil)
    }

    @Test func racesOnOneHill() throws {
        let over = SyntheticCourse(corners: [(-600, 100), (0, 700), (300, 900), (900, 900), (1300, 700), (1700, 1300)], hills: [(1049, 1649, 0.05)])
        let own = CourseRun(course: loop), others = [CourseRun(course: loop, speed: 2.7), CourseRun(course: over, speed: 3.2)]
        let raced = try race(own, others, onHill: true), race = raced.race
        #expect(race.start > 250 && race.rivals.count == 2)
        #expect(abs(race.end - race.start - own.time(from: 910, to: 1490)) < 12)
        #expect(raced.positions(at: race.start).allSatisfy { $0.gap == 0 && $0.place != nil })
        for (position, rival) in zip(raced.positions(at: race.end), race.rivals) {
            #expect(abs(try #require(position.gap) - (rival.attempt.time - (race.end - race.start))) < 3)
        }
    }

    @Test func nobodyToRace() throws {
        let recording = CourseRun(course: loop).recording(), run = RunAnalysis(recording), track = try #require(RouteTrack(recording, run))
        #expect(Race(run, on: track, against: []) == nil)
        let other = try #require(CourseRun(course: loop.reversed).trace())
        let listed = HealthRun(id: UUID(), activity: .run, startedAt: .now, time: 0, distance: 0, weather: nil)
        #expect(Race(run, on: track, against: [(Attempt(listed, time: 1, heartRate: nil, start: 0, end: 1), other)]) == nil)
    }
}

@Suite struct TagLayoutTests {
    @Test func labelsNeverCoverEachOther() {
        var random = SeededRandom(seed: 3), layout = TagLayout(), jumps = 0, before: [TagLayout.Offset] = []
        for step in 0..<500 {
            // From all in one place to spread over the screen.
            let spread = Double(step % 100) * 2
            let tags = (0..<5).map { index in
                TagLayout.Tag(
                    x: 200 + sin(Double(index) * 2 + Double(step) / 60) * spread, y: 300 + cos(Double(index) * 3) * spread,
                    width: 56 + random.next(within: 2), height: 24
                )
            }
            let offsets = layout.offsets(for: tags)
            for a in tags.indices {
                for b in tags.indices where b > a {
                    let x = abs(tags[a].x + offsets[a].x - tags[b].x - offsets[b].x), y = abs(tags[a].y + offsets[a].y - tags[b].y - offsets[b].y)
                    #expect(x >= (tags[a].width + tags[b].width) / 2 || y >= 24)
                }
            }
            if before.count == 5 { jumps += zip(before, offsets).count { abs($0.x - $1.x) > 5 || abs($0.y - $1.y) > 5 } }
            before = offsets
        }
        // Five times apart from one place, each label moves away and comes back.
        #expect(jumps < 80, "\(jumps)")
        #expect(layout.offsets(for: []).isEmpty)
    }

    /// Everyone starts in one place. A label that stays far away after that
    /// looks like it belongs to someone else.
    @Test func labelsComeBackToTheirDots() {
        var layout = TagLayout(), offsets: [TagLayout.Offset] = []
        for spread in stride(from: 0.0, through: 120, by: 1) {
            offsets = layout.offsets(for: (0..<5).map { TagLayout.Tag(x: 200, y: 600 - Double($0) * spread, width: 50, height: 19) })
        }
        #expect(offsets.allSatisfy { abs($0.y) < 30 }, "\(offsets)")
    }

    @Test func oneLabelIsAboveItsDot() {
        var layout = TagLayout()
        #expect(layout.offsets(for: [.init(x: 0, y: 0, width: 10, height: 10)]).first?.x == 0)
    }
}
