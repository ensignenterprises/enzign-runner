import Foundation
import Testing
@testable import RunnerCore

/// Tries to make shared routes show where someone lives.
@Suite struct HiddenPlacesTests {
    /// Runs away from home, comes back past it at a random distance and keeps
    /// going, with GPS going wrong in random ways at both ends.
    private struct Trial: CustomStringConvertible {
        let seed: UInt64
        var recording = RunRecording(startedAt: Date(timeIntervalSince1970: 1_800_000_000), elapsed: 0)
        var home = Trial.point(0, 0, 0, 5)
        var finish = Trial.point(0, 0, 0, 5)
        var description: String { "seed \(seed)" }

        static func point(_ time: Double, _ north: Double, _ east: Double, _ accuracy: Double) -> RoutePoint {
            RoutePoint(
                time: time, latitude: 30 + north / 111_195, longitude: -40 + east / (111_195 * cos(30 * .pi / 180)),
                altitude: 0, accuracy: accuracy, altitudeAccuracy: 3
            )
        }

        init(seed: UInt64) {
            self.seed = seed
            var random = SeededRandom(seed: seed &* 7919 &+ 13)
            func pick(_ low: Double, _ high: Double) -> Double { (low + high) / 2 + random.next(within: (high - low) / 2) }
            func chance(_ share: Double) -> Bool { pick(0, 1) < share }

            let speed = pick(1, 4.5), out = pick(900, 2500), past = pick(1500, 4000), side = pick(-300, 300)
            let total = 2 * out + past, elapsed = (total / speed).rounded()
            func place(_ time: Double) -> (north: Double, east: Double) {
                let run = min(time * speed, total)
                if run <= out { return (run, 0) }
                // Moves over to `side` by the time it passes home.
                return (2 * out - run, side * min(1, (run - out) / (out * 0.6)))
            }
            let lock = chance(0.5) ? pick(0, 200) : 0, dropout = chance(0.5) ? pick(0, 200) : 0
            let drift = chance(0.4) ? pick(5, 45) : 0, driftNorth = pick(-300, 300), driftEast = pick(-300, 300)
            let accuracy = pick(4, 45), biasAngle = pick(0, 2 * .pi), bias = accuracy * pick(0, 1)
            let keepsBadPoints = chance(0.5)

            for time in stride(from: 0, through: elapsed, by: 1) {
                var (north, east) = place(time)
                let isLost = time < lock || time > elapsed - dropout
                if isLost && !keepsBadPoints { continue }
                let left = max(0, 1 - (time - lock) / max(drift, 1))
                if drift > 0 && time >= lock && left > 0 {
                    north += driftNorth * left
                    east += driftEast * left
                }
                recording.route.append(Self.point(
                    time, north + bias * cos(biasAngle), east + bias * sin(biasAngle), isLost ? 65 : accuracy
                ))
            }
            // A few old or wild positions that claim to be good.
            for _ in 0..<Int(pick(0, 4)) {
                let time = chance(0.5) ? pick(-30, max(lock, 5)) : pick(elapsed - max(dropout, 5), elapsed)
                recording.route.append(Self.point(time, pick(-1500, 1500), pick(-1500, 1500), pick(5, 50)))
            }
            recording.route.sort { $0.time < $1.time }

            let hasDistance = chance(0.7), firstSample = pick(0, 20)
            if hasDistance {
                for start in stride(from: firstSample, to: elapsed, by: 2.5) {
                    let end = min(start + 2.5, elapsed)
                    recording.distance.append(Measured(start: start, end: end, amount: (end - start) * speed))
                }
            }
            if chance(0.4) {
                let start = pick(0, 90)
                recording.pauses = [Span(start: start, end: start + 0.5)]
            }
            recording.elapsed = elapsed
            let (north, east) = place(elapsed)
            finish = Self.point(elapsed, north, east, 5)
        }

        /// The closest the drawn line comes to home or the finish.
        func closest(_ key: PrivacyKey) -> Double? {
            RouteShape.thinned(RouteShape.visible(recording, key: key)).flatMap { line in
                zip(line, line.dropFirst()).flatMap { a, b in
                    [home.distance(toLineFrom: a, to: b), finish.distance(toLineFrom: a, to: b)]
                }
            }.min()
        }
    }

    @Test func nothingWithin200MetersIsEverDrawn() {
        var drawn = 0
        for seed in 0..<400 {
            let trial = Trial(seed: UInt64(seed))
            guard let closest = trial.closest(PrivacyKey(value: UInt64(seed) &* 0x9E37_79B9)) else { continue }
            drawn += 1
            #expect(closest >= 200, "\(trial) came within \(closest) m")
        }
        // Hiding everything would pass too, so most routes must still show.
        #expect(drawn > 250, "only \(drawn) routes were drawn")
    }

    @Test func anOrdinaryRunKeepsMostOfItsRoute() {
        let recording = SyntheticRun(legs: [.init(meters: 8000, grade: 0, speed: 3)], turn: 360 / (8000 / 3)).recording()
        let drawn = RouteShape.visible(recording, key: PrivacyKey(value: 5)).reduce(0) { $0 + $1.count }
        #expect(Double(drawn) > 0.7 * Double(recording.route.count))
    }

    @Test func unsteadyGPSDrawsNothing() {
        var recording = SyntheticRun(legs: [.init(meters: 6000, grade: 0, speed: 3)]).recording()
        recording.route = recording.route.enumerated().filter { $0.offset % 20 == 0 }.map(\.element)
        #expect(RouteShape(recording, key: PrivacyKey(value: 5)) == nil)
    }
}
