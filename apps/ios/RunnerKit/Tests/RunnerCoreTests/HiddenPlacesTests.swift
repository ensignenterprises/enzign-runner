import Foundation
import Testing
@testable import RunnerCore

/// Tries to make shared routes show where someone lives.
@Suite struct HiddenPlacesTests {
    /// Runs away from home, comes back past it at a random distance and keeps
    /// going, while GPS, pauses and measured distance go wrong in random ways.
    private struct Trial: CustomStringConvertible {
        let seed: UInt64
        var recording = RunRecording(startedAt: Date(timeIntervalSince1970: 1_800_000_000), elapsed: 0)
        let home = Trial.point(0, (0, 0), 5)
        var finish = Trial.point(0, (0, 0), 5)
        var description: String { "seed \(seed)" }

        typealias Place = (north: Double, east: Double)
        private struct Leg {
            var to: Place
            var speed: Double
            var isPaused = false
        }

        static func point(_ time: Double, _ place: Place, _ accuracy: Double) -> RoutePoint {
            RoutePoint(
                time: time, latitude: 30 + place.north / 111_195,
                longitude: -40 + place.east / (111_195 * cos(30 * .pi / 180)),
                altitude: 0, accuracy: accuracy, altitudeAccuracy: 3
            )
        }

        init(seed: UInt64) {
            self.seed = seed
            var random = SeededRandom(seed: seed &* 7919 &+ 13)
            func pick(_ low: Double, _ high: Double) -> Double { (low + high) / 2 + random.next(within: (high - low) / 2) }
            func chance(_ share: Double) -> Bool { pick(0, 1) < share }
            func near(_ place: Place, _ meters: Double) -> Place {
                let angle = pick(0, 2 * .pi)
                return (place.north + meters * cos(angle), place.east + meters * sin(angle))
            }

            // One in twenty is long enough for the picture to skip many points.
            let isLong = chance(0.05), scale = isLong ? 8.0 : 1
            let speed = pick(1, 4.5), side = pick(-300, 300)
            var legs: [Leg] = []
            if chance(0.4) {
                // Pauses soon after starting and walks somewhere else.
                let first: Place = (pick(5, 90) * speed, 0)
                legs.append(Leg(to: first, speed: speed))
                legs.append(Leg(to: near(first, pick(1, 900)), speed: pick(0.8, 2.8), isPaused: true))
            }
            legs.append(Leg(to: (pick(900, 2500) * scale, 0), speed: speed))
            legs.append(Leg(to: (300, side), speed: speed))
            let end: Place = (-pick(1500, 4000), side)
            legs.append(Leg(to: end, speed: speed))
            if chance(0.3) {
                legs.append(Leg(to: near(end, pick(1, 900)), speed: pick(0.8, 2.8), isPaused: true))
            }

            // The true position every second.
            var truth: [(place: Place, isPaused: Bool)] = [((0, 0), false)]
            var here: Place = (0, 0)
            for leg in legs {
                let north = leg.to.north - here.north, east = leg.to.east - here.east
                let seconds = max(1, (hypot(north, east) / leg.speed).rounded(.up))
                if leg.isPaused {
                    let start = Double(truth.count - 1)
                    recording.pauses.append(Span(start: start, end: start + seconds))
                }
                for second in stride(from: 1, through: seconds, by: 1) {
                    let share = second / seconds
                    truth.append(((here.north + north * share, here.east + east * share), leg.isPaused))
                }
                here = leg.to
            }
            let elapsed = Double(truth.count - 1)
            recording.elapsed = elapsed
            finish = Self.point(elapsed, here, 5)

            let lock = chance(0.5) ? pick(0, 200) : 0, dropout = chance(0.5) ? pick(0, 200) : 0
            let settle = chance(0.4) ? pick(5, 45) : 0, settleFrom = near((0, 0), pick(0, 300))
            // Or the first point is right and the next ones wander off.
            let wander = settle == 0 && chance(0.3) ? near((0, 0), pick(0, 0.9)) : (0, 0)
            let gapStart = pick(0.2, 0.7) * elapsed, gapEnd = gapStart + (chance(0.4) ? pick(30, 600) : 0)
            let accuracy = pick(4, 45), bias = near((0, 0), accuracy * pick(0, 1)), keepsBadPoints = chance(0.5)
            for (index, actual) in truth.enumerated() where !actual.isPaused {
                let time = Double(index), isLost = time < lock || time > elapsed - dropout
                if isLost && !keepsBadPoints || (gapStart..<gapEnd).contains(time) { continue }
                var (north, east) = actual.place
                let left = settle > 0 && time >= lock ? max(0, 1 - (time - lock) / settle) : 0
                let lost = time >= lock && time < lock + 90 ? time - lock : 0
                north += bias.north + settleFrom.north * left + wander.0 * lost
                east += bias.east + settleFrom.east * left + wander.1 * lost
                recording.route.append(Self.point(time, (north, east), isLost ? 65 : accuracy))
            }
            // A few old or wild positions that claim to be good.
            for _ in 0..<Int(pick(0, 4)) {
                let time = chance(0.5) ? pick(-30, max(lock, 5)) : pick(elapsed - max(dropout, 5), elapsed + 10)
                recording.route.append(Self.point(time, (pick(-1500, 1500), pick(-1500, 1500)), pick(5, 50)))
            }
            recording.route.sort { $0.time < $1.time }

            if chance(0.7) {
                // Steps can read low or high.
                let error = pick(0.82, 1.1), firstSample = Int(pick(0, 20))
                for index in truth.indices.dropFirst(firstSample + 1) where !truth[index].isPaused {
                    let a = truth[index - 1].place, b = truth[index].place
                    recording.distance.append(Measured(
                        start: Double(index - 1), end: Double(index),
                        amount: error * hypot(b.north - a.north, b.east - a.east)
                    ))
                }
            }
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

    private func closest(_ recording: RunRecording, key: PrivacyKey) -> Double {
        let home = Trial.point(0, (0, 0), 5)
        return RouteShape.thinned(RouteShape.visible(recording, key: key)).flatMap { line in
            zip(line, line.dropFirst()).map { home.distance(toLineFrom: $0, to: $1) }
        }.min() ?? .infinity
    }

    /// Straight legs through these places at 3 m/s, one point a second.
    private func run(_ places: [Trial.Place], from start: Double = 0) -> RunRecording {
        var recording = RunRecording(startedAt: Date(timeIntervalSince1970: 1_800_000_000), elapsed: start)
        for (a, b) in zip(places, places.dropFirst()) {
            let meters = hypot(b.north - a.north, b.east - a.east), seconds = Int(meters / 3)
            for second in 0..<seconds {
                let share = Double(second) / Double(seconds)
                recording.route.append(Trial.point(
                    recording.elapsed, (a.north + (b.north - a.north) * share, a.east + (b.east - a.east) * share), 5
                ))
                recording.distance.append(Measured(start: recording.elapsed, end: recording.elapsed + 1, amount: 3))
                recording.elapsed += 1
            }
        }
        return recording
    }

    // The next four once broke the rule.

    @Test func walkingWhilePausedStillHidesHome() {
        // Paused after 5 s, walked 600 m, resumed, and GPS locked 5 s later.
        var recording = run([(600, 0), (3000, 0), (0, 60), (-4000, 60)], from: 435)
        recording.pauses = [Span(start: 5, end: 435)]
        recording.route.removeAll { $0.time < 440 }
        for key in 0..<40 { #expect(closest(recording, key: PrivacyKey(value: UInt64(key) &* 0xABCDEF)) >= 200) }
    }

    @Test func distanceThatReadsLowStillHidesHome() {
        var recording = run([(0, 0), (3000, 0), (-60, 0), (-60, 4000)])
        recording.route.removeAll { $0.time < 300 }
        for index in recording.distance.indices { recording.distance[index].amount *= 0.85 }
        for key in 0..<40 { #expect(closest(recording, key: PrivacyKey(value: UInt64(key) &* 0xABCDEF)) >= 200) }
    }

    @Test func gpsThatWandersOffStillHidesHome() {
        var recording = run([(0, 0), (3000, 0), (3000, 400), (-4000, 210)])
        for index in 0..<61 { recording.route[index].latitude += 0.9 * Double(index) / 111_195 }
        for key in 0..<40 { #expect(closest(recording, key: PrivacyKey(value: UInt64(key) &* 0xABCDEF)) >= 200) }
    }

    @Test func thinningKeepsBothEndsOfAGap() {
        let line = (0..<4000).map { Trial.point(Double($0), (Double($0) * 3, 0), 5) }
        let gap = Array(line[..<1013] + line[1400...])
        let kept = RouteShape.thinned([gap])[0]
        #expect(kept.contains(gap[1012]) && kept.contains(gap[1013]))
        #expect(kept.count < 500)
    }

    @Test func anOrdinaryRunKeepsMostOfItsRoute() {
        let recording = SyntheticRun(legs: [.init(meters: 8000, grade: 0, speed: 3)], turn: 360 / (8000 / 3)).recording()
        let drawn = RouteShape.visible(recording, key: PrivacyKey(value: 5)).reduce(0) { $0 + $1.count }
        #expect(Double(drawn) > 0.65 * Double(recording.route.count))
    }

    @Test func unsteadyGPSDrawsNothing() {
        var recording = SyntheticRun(legs: [.init(meters: 6000, grade: 0, speed: 3)]).recording()
        recording.route = recording.route.enumerated().filter { $0.offset % 20 == 0 }.map(\.element)
        #expect(RouteShape(recording, key: PrivacyKey(value: 5)) == nil)
    }
}
