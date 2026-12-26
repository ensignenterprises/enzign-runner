import Foundation
import Testing
@testable import RunnerCore

private let loop = SyntheticCourse.loop, road = SyntheticCourse.road

private func isSame(_ a: CourseRun, _ b: CourseRun) throws -> Bool {
    TraceMatch.isSameWay(try #require(a.trace()), try #require(b.trace())) != nil
}

@Suite struct RouteMatchTests {
    /// A stick with a loop at its end.
    private static let lollipop = SyntheticCourse(corners: [(0, 0), (0, 1000), (400, 1400), (0, 1800), (-400, 1400), (0, 1000), (0, 0)])

    @Test(arguments: [GPSError.jumpy(7), .drifting(5), .drifting(10)]) func findsTheSameRoute(error: GPSError) throws {
        for (index, course) in [loop, road, road.thereAndBack, loop.laps(2), Self.lollipop].enumerated() {
            for seed in 0..<UInt64(3) {
                let first = CourseRun(course: course, error: error, seed: 2 * seed)
                // Another pace, another device, and up to 75 m further along a loop.
                let shift = course.isLoop ? 25 * Double(seed + 1) : 0
                let second = CourseRun(
                    course: course, speed: 2.6, pacing: { 1 + 0.1 * sin($0 / 400) }, startsAt: shift, endsAt: shift,
                    error: error, stretch: 1.03, seed: 2 * seed + 1
                )
                #expect(try isSame(first, second), "course \(index), seed \(seed)")
            }
        }
    }

    @Test(arguments: [GPSError.jumpy(7), .drifting(5), .drifting(10)]) func neverMixesUpTwoRoutes(error: GPSError) throws {
        let block = SyntheticCourse(corners: [
            (0, 0), (0, 700), (300, 900), (900, 900), (1300, 700), (1300, 500), (1420, 500), (1420, 300), (1300, 300),
            (1300, 100), (1000, -200), (400, -200), (0, 0),
        ])
        let nextStreet = SyntheticCourse(corners: [
            (0, 0), (0, 700), (300, 960), (900, 960), (1300, 700), (1300, 100), (1000, -200), (400, -200), (0, 0),
        ])
        let others = [
            (loop, loop.reversed), (road, road.reversed), (loop, block), (loop, nextStreet), (loop, loop.laps(2)),
            (Self.lollipop, Self.lollipop.reversed), (road, road.thereAndBack),
        ]
        for (index, (first, second)) in others.enumerated() {
            for seed in 0..<UInt64(2) {
                let a = CourseRun(course: first, error: error, seed: 2 * seed)
                let b = CourseRun(course: second, error: error, seed: 2 * seed + 1)
                #expect(try !isSame(a, b), "pair \(index), seed \(seed)")
            }
        }
    }

    @Test func aPauseIsNoOtherRoute() throws {
        #expect(try isSame(CourseRun(course: loop), CourseRun(course: loop, error: .drifting(5), pause: (2000, 240))))
    }

    /// Each stop adds points, and a city run has many.
    @Test func trafficLightsAreNoOtherRoute() throws {
        let there = Self.long(5500), lights = stride(from: 150.0, to: 5400, by: 230).map { $0 }
        #expect(lights.count > 20)
        for (index, course) in [there, loop].enumerated() {
            for seed in 0..<UInt64(3) {
                let stopping = CourseRun(course: course, error: .drifting(5), lights: lights.filter { $0 < course.length }, seed: 2 * seed)
                let going = CourseRun(course: course, error: .drifting(5), seed: 2 * seed + 1)
                #expect(try isSame(stopping, going) && isSame(going, stopping), "course \(index), seed \(seed)")
            }
        }
    }

    /// A road of some length with a few bends.
    private static func long(_ meters: Double) -> SyntheticCourse {
        let part = meters / 10
        var corners: [SyntheticCourse.Corner] = []
        for index in 0...10 { corners.append((Double(index) * part * 0.8, index % 2 == 0 ? 0 : part * 0.6)) }
        return SyntheticCourse(corners: corners)
    }

    /// The clock can't tell a faster run from a shorter one.
    @Test(arguments: [GPSError.none, .drifting(5), .drifting(10)]) func aShortenedRunIsAnotherRoute(error: GPSError) throws {
        let way = Self.long(10_000), back = Self.long(5000).thereAndBack, early = Self.cut(Self.long(5000), by: 60).thereAndBack
        for seed in 0..<UInt64(3) {
            func run(_ course: SyntheticCourse, _ number: UInt64, cut: Double = 0, stretch: Double = 1) -> CourseRun {
                CourseRun(course: course, startsAt: cut, endsAt: -cut, error: error, stretch: stretch, seed: 10 * seed + number)
            }
            #expect(try !isSame(run(way, 0), run(way, 1, cut: 60)) && !isSame(run(way, 0), run(way, 2, cut: 85)))
            #expect(try !isSame(run(back, 3), run(early, 4)), "seed \(seed)")
            // Another device measures more, which is no longer way, and nobody starts at the same spot.
            #expect(try isSame(run(way, 5), run(way, 6, cut: 10, stretch: 1.03)) && isSame(run(back, 7), run(back, 8, cut: 10, stretch: 0.98)))
        }
    }

    private static func cut(_ course: SyntheticCourse, by meters: Double) -> SyntheticCourse {
        SyntheticCourse(corners: course.corners.dropLast() + [course.place(at: course.length - meters)])
    }

    @Test func smallGapsAreFineAndLongOnesAreNot() throws {
        #expect(try isSame(CourseRun(course: loop), CourseRun(course: loop, gap: (2000, 2150))))
        #expect(try !isSame(CourseRun(course: loop), CourseRun(course: loop, gap: (2000, 2600))))
        // GPS that starts late or stops early.
        #expect(try isSame(CourseRun(course: loop), CourseRun(course: loop, gap: (-1, 80))))
        #expect(try !isSame(CourseRun(course: loop), CourseRun(course: loop, gap: (-1, 400))))
    }

    @Test func keepsWhatATraceNeeds() throws {
        let trace = try #require(CourseRun(course: loop, error: .jumpy(7), pause: (2000, 60), bpm: 147).trace())
        let file = SavedFile<RunTrace>(url: FileManager.default.temporaryDirectory.appendingPathComponent("trace-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: file.url) }
        try file.write(trace)
        guard case .value(let read) = try file.read() else { Issue.record("It wasn't saved"); return }
        #expect(read.points.count == trace.points.count && read.climbs == trace.climbs && read.total == trace.total)
        #expect(zip(read.points, trace.points).allSatisfy { $0.meters(to: $1) < 0.02 && abs($0.time - $1.time) < 0.06 })
        #expect(read.points.count { $0.isAfterGap } == 1 && read.points.allSatisfy { $0.heartRate == 147 })
        #expect(abs(read.length - loop.length) < 30 && read.climbs.count == 1)
        #expect(try Data(contentsOf: file.url).count < 40 * trace.points.count)
    }

    @Test func aTreadmillHasNoTrace() {
        var recording = CourseRun(course: loop).recording()
        recording.route = []
        let run = HealthRun(id: UUID(), activity: .run, startedAt: recording.startedAt, time: 1, distance: 1, weather: nil)
        let parts = RunSummary.make(run, from: recording, key: nil, version: 1, at: .now)
        #expect(parts.trace == nil && parts.summary.hasTrace == false)
    }
}

@Suite struct HillLineTests {
    private func line(_ run: CourseRun) throws -> HillLine {
        let trace = try #require(run.trace())
        #expect(trace.climbs.count == 1)
        let climb = try #require(trace.climbs.first)
        return try #require(HillLine(climb, of: trace))
    }

    private func crossings(_ line: HillLine, _ run: CourseRun) throws -> [HillLine.Crossing] {
        line.crossings(in: try #require(run.trace()))
    }

    @Test func findsTheHillWhereItIs() throws {
        let line = try line(CourseRun(course: loop))
        // The gentle ends of a hill are left out.
        #expect(abs(line.length - 590) <= 30 && abs(line.gain / line.length - 0.05) < 0.003)
    }

    /// The same effort must come out the same within a tie. Errors that drift
    /// are the hard case, because they don't average out.
    @Test(arguments: [GPSError.jumpy(7), .drifting(7)]) func theSameEffortTakesTheSameTime(error: GPSError) throws {
        let line = try line(CourseRun(course: loop, error: error, seed: 99))
        var times: [Double] = []
        for seed in 0..<UInt64(20) {
            let run = CourseRun(
                course: loop, startsAt: 20 * Double(seed % 4), error: error, stretch: 1 + 0.01 * Double(seed % 4), seed: seed
            )
            let all = try crossings(line, run)
            #expect(all.count == 1 && all.allSatisfy(\.isClean))
            times += all.map(\.time)
        }
        // The first run fixes where the lines are, so only the times next to
        // each other matter.
        let middle = times.sorted()[times.count / 2]
        #expect(times.allSatisfy { abs($0 - middle) <= Attempts.tie }, "\(times)")
        let pairs = zip(times, times.dropFirst()).map { abs($0 - $1) }
        #expect(pairs.count { $0 <= Attempts.tie } >= pairs.count - 1, "\(pairs)")
    }

    @Test func onlyTheSameWayUpCounts() throws {
        let line = try line(CourseRun(course: loop))
        #expect(try crossings(line, CourseRun(course: loop.reversed)).isEmpty)
        #expect(try crossings(line, CourseRun(course: loop.laps(3))).count == 3)
        // Crosses both lines, but takes a long way around in between.
        let around = SyntheticCourse(corners: [(0, 0), (0, 700), (300, 900), (450, 900), (450, 1200), (700, 1200), (700, 900), (900, 900), (1300, 700)])
        #expect(try crossings(line, CourseRun(course: around)).isEmpty)
        // Another route that shares only the hill.
        let other = SyntheticCourse(corners: [(-600, 100), (0, 700), (300, 900), (900, 900), (1300, 700), (1700, 1300)])
        #expect(try crossings(line, CourseRun(course: other, error: .drifting(5))).count == 1)
    }

    @Test func aPauseOrAGapIsLeftOut() throws {
        let line = try line(CourseRun(course: loop))
        #expect(try crossings(line, CourseRun(course: loop, pause: (1200, 60))).map(\.isClean) == [false])
        #expect(try crossings(line, CourseRun(course: loop, gap: (1100, 1250))).map(\.isClean) == [false])
        for pause in [600.0, 1800] {
            let all = try crossings(line, CourseRun(course: loop, pause: (pause, 60)))
            #expect(all.count == 1 && all[0].isClean)
        }
    }

    @Test func smallHillsDontCount() throws {
        for (from, to, grade) in [(900.0, 1150.0, 0.07), (900, 1500, 0.024), (900, 1220, 0.04)] {
            var course = loop
            course.hills = [(from, to, grade)]
            #expect(try #require(CourseRun(course: course, heightError: 0).trace()).climbs.isEmpty)
        }
    }

    @Test func knowsTheHeartRateOnTheHill() throws {
        let line = try line(CourseRun(course: loop))
        let all = try crossings(line, CourseRun(course: loop, bpm: 163))
        #expect(abs(try #require(all.first?.heartRate) - 163) < 0.1)
    }
}
