import Foundation
import Testing
@testable import RunnerCore

/// A course whose climb is known, to compare with what the app says.
struct KnownCourse: CustomTestStringConvertible, Sendable {
    let testDescription: String
    /// Meters climbed, by adding up the course itself.
    let climb: Double
    fileprivate let legs: [SyntheticRun.Leg]

    fileprivate init(_ name: String, _ legs: [SyntheticRun.Leg]) {
        (testDescription, self.legs) = (name, legs)
        climb = legs.reduce(0) { $0 + max(0, $1.meters * $1.grade) }
    }

    /// 25 laps of a running track.
    static let track = Self("flat 10 km", [.init(meters: 10_000, grade: 0, speed: 3)])
    static let rolling = Self("ten hills of 10 m", (0..<10).flatMap { _ in
        [.init(meters: 500, grade: 0.02, speed: 3), .init(meters: 500, grade: -0.02, speed: 3)]
    })
    static let mountain = Self("one hill of 200 m", [
        .init(meters: 4000, grade: 0.05, speed: 3), .init(meters: 4000, grade: -0.05, speed: 3),
    ])
}

/// How a sensor gets the height wrong: this many meters (one standard
/// deviation), and mostly the same as `lasts` seconds before.
struct HeightError: Sendable {
    var meters: Double
    var lasts: Double

    /// Wind and steps on a phone in a pocket.
    static let calm = Self(meters: 0.3, lasts: 0.1), windy = Self(meters: 0.7, lasts: 10), stormy = Self(meters: 1, lasts: 10)
    static let gps = Self(meters: 5, lasts: 60)

    func values(_ count: Int, seed: UInt64) -> [Double] {
        var random = SeededRandom(seed: seed &* 7919 &+ 13)
        for _ in 0..<4 { _ = random.next(within: 1) }
        /// The middle of a bell curve, from adding up even ones.
        func bell() -> Double { (0..<12).reduce(0) { sum, _ in sum + random.next(within: 0.5) } * meters }
        let keeps = exp(-1 / lasts), adds = (1 - keeps * keeps).squareRoot()
        var error = bell()
        return (0..<count).map { _ in
            error = error * keeps + bell() * adds
            return error
        }
    }
}

@Suite struct ClimbTests {
    /// Records a course with a phone. `barometer` is the share of the run it works for.
    private func record(_ course: KnownCourse, _ error: HeightError, seed: UInt64, barometer: Double = 1) -> RunRecorder {
        let run = SyntheticRun(legs: course.legs).recording(), count = run.route.count
        let gps = HeightError.gps.values(count, seed: seed), air = error.values(count, seed: seed + 50)
        var recorder = RunRecorder(.run, startedAt: run.startedAt)
        for (index, truth) in run.route.enumerated() {
            var point = truth
            point.altitude += gps[index]
            point.altitudeAccuracy = 8
            recorder.apply(.location(point))
            guard Double(index) < barometer * Double(count) else { continue }
            recorder.apply(.height(truth.altitude - 100 + air[index], session: 0, time: truth.time))
        }
        recorder.apply(.finished(time: run.elapsed))
        return recorder
    }

    /// The live number and the saved run, for every kind of course and weather.
    @Test(arguments: [KnownCourse.track, .rolling, .mountain], [HeightError.calm, .windy])
    func theBarometerMatchesAKnownCourse(course: KnownCourse, error: HeightError) throws {
        for seed in UInt64(1)...3 {
            let recorder = record(course, error, seed: seed)
            let live = try #require(recorder.climb), saved = try #require(RunAnalysis(recorder.recording()).total.gain)
            #expect(abs(live - course.climb) < 15, "live \(live), really \(course.climb)")
            #expect(abs(saved - course.climb) < 15, "saved \(saved), really \(course.climb)")
        }
    }

    /// This showed about 200 m climbed.
    @Test func aStormOnFlatGroundIsNotAMountain() throws {
        for seed in UInt64(1)...3 {
            let recorder = record(.track, .stormy, seed: seed)
            #expect(try #require(recorder.climb) < 45)
            #expect(try #require(RunAnalysis(recorder.recording()).total.gain) < 45)
        }
    }

    /// This showed 80 to 430 m climbed.
    @Test(arguments: [
        (HeightError(meters: 2, lasts: 30), 3.0), (HeightError(meters: 3, lasts: 60), 5.0),
        (HeightError(meters: 5, lasts: 60), 10.0), (HeightError(meters: 10, lasts: 60), 20.0),
    ] as [(HeightError, Double)])
    func wanderingGPSIsNotAClimb(error: HeightError, accuracy: Double) throws {
        for seed in UInt64(1)...3 {
            for course in [KnownCourse.track, .mountain] {
                var recording = SyntheticRun(legs: course.legs).recording()
                for (index, meters) in error.values(recording.route.count, seed: seed).enumerated() {
                    recording.route[index].altitude += meters
                    recording.route[index].altitudeAccuracy = accuracy
                }
                let run = RunAnalysis(recording), gain = try #require(run.total.gain)
                #expect(abs(gain - course.climb) < 15, "\(gain), really \(course.climb)")
                if course.climb == 0 { #expect(run.sections.map(\.terrain) == [.flat]) }
            }
        }
    }

    /// GPS says another height than the barometer, which looked like a hill.
    @Test func aBarometerThatStopsIsNotAClimb() throws {
        for seed in UInt64(1)...3 {
            for share in [0.5, 0.97] {
                let gain = try #require(RunAnalysis(record(.track, .calm, seed: seed, barometer: share).recording()).total.gain)
                #expect(gain < (share > 0.9 ? 1 : 30), "\(gain) with \(share)")
            }
        }
    }

    @Test func aLiftDuringAPauseIsNotAClimb() throws {
        let level = SyntheticRun(legs: [.init(meters: 6000, grade: 0, speed: 3)]).recording()
        var recorder = RunRecorder(.run, startedAt: level.startedAt)
        for var point in level.route {
            if point.time == 1001 { for event in [RunRecorder.Event.paused(time: 1000), .resumed(time: 1600)] { recorder.apply(event) } }
            let lift = point.time > 1000 ? 40.0 : 0
            if lift > 0 { point.time += 600 }
            point.altitude += lift
            recorder.apply(.location(point))
            recorder.apply(.height(lift, session: 0, time: point.time))
        }
        recorder.apply(.finished(time: level.elapsed + 600))
        let run = RunAnalysis(recorder.recording())
        #expect(try #require(recorder.climb) < 1)
        #expect(try #require(run.total.gain) < 1)
        #expect(run.sections.map(\.terrain) == [.flat])
        // The chart still shows how high it really was.
        #expect(abs(try #require(run.highest) - 140) < 1)
        #expect(abs(try #require(run.points.first?.altitude) - 100) < 1)
        #expect(abs(try #require(run.points.last?.altitude) - 140) < 1)
    }

    /// Apple sometimes sends a height that is far off, also right after a pause.
    @Test(arguments: [400, 799, 800, 801, 802], [-20.0, 1500])
    func oneWrongReadingIsNotAClimb(index: Int, error: Double) throws {
        for pause in [nil, 300.0] {
            var run = SyntheticRun(legs: [.init(meters: 2400, grade: 0, speed: 3), .init(meters: 2400, grade: 0, speed: 3)])
            run.pauseAfterLeg = pause.map { [0: $0] } ?? [:]
            for barometerAccuracy in [nil, 3.0] {
                var recording = run.recording()
                recording.barometerAccuracy = barometerAccuracy
                recording.route[index].altitude += error
                let analysis = RunAnalysis(recording)
                #expect(try #require(analysis.total.gain) < 1)
                #expect(abs(try #require(analysis.highest) - 100) < 1)
            }
        }
    }

    @Test(arguments: [0.0, 11, 40]) func aLiftIsNotAClimbWithReadingsMissing(seconds: Double) throws {
        var run = SyntheticRun(legs: [.init(meters: 2400, grade: 0, speed: 3), .init(meters: 2400, grade: 0, speed: 3)])
        run.pauseAfterLeg = [0: 300]
        var recording = run.recording()
        recording.barometerAccuracy = 3
        let resumed = recording.pauses[0].end
        for index in recording.route.indices where recording.route[index].time >= resumed {
            recording.route[index].altitude += 40
            if recording.route[index].time < resumed + seconds { recording.route[index].altitudeAccuracy = -1 }
        }
        #expect(try #require(RunAnalysis(recording).total.gain) < 1)
    }

    @Test func aPauseHalfwayUpKeepsTheClimb() throws {
        var run = SyntheticRun(legs: [.init(meters: 1000, grade: 0.05, speed: 3), .init(meters: 1000, grade: 0.05, speed: 3)])
        run.pauseAfterLeg = [0: 300]
        let recording = run.recording()
        var recorder = RunRecorder(.run, startedAt: recording.startedAt)
        for point in recording.route {
            if point.time > recording.pauses[0].start, recorder.state == .recording, recorder.lastTime <= recording.pauses[0].start {
                recorder.apply(.paused(time: recording.pauses[0].start))
                recorder.apply(.resumed(time: recording.pauses[0].end))
            }
            recorder.apply(.location(point))
            recorder.apply(.height(point.altitude - 100, session: 0, time: point.time))
        }
        recorder.apply(.finished(time: recording.elapsed))
        #expect(abs(try #require(recorder.climb) - 100) < 3)
        #expect(abs(try #require(RunAnalysis(recorder.recording()).total.gain) - 100) < 3)
    }
}
