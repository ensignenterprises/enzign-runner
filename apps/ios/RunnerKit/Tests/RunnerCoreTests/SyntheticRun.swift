import Foundation
@testable import RunnerCore

/// Builds a made-up run from legs with a known slope and speed, so tests can
/// compare results with the truth. It starts in the ocean, not near anyone.
struct SyntheticRun {
    struct Leg {
        var meters: Double
        var grade: Double
        var speed: Double
        var bpm: Double = 150
        /// Kilocalories per minute.
        var burn: Double = 12
    }

    var activity = Activity.run
    var legs: [Leg]
    /// Seconds standing still with the watch paused, after a leg.
    var pauseAfterLeg: [Int: Double] = [:]
    /// Seconds resting with the watch still running, after a leg.
    var restAfterLeg: [Int: Double] = [:]
    /// Meters of random error in each recorded altitude and position.
    var altitudeNoise = 0.0
    var positionNoise = 0.0
    /// Degrees the direction changes each second.
    var turn = 0.0

    func recording() -> RunRecording {
        var random = SeededRandom(seed: 7)
        var run = RunRecording(activity: activity, startedAt: Date(timeIntervalSince1970: 1_800_000_000), elapsed: 0)
        var time = 0.0, height = 100.0, north = 0.0, east = 0.0, heading = 0.0, total = 0.0

        func record() {
            run.route.append(RoutePoint(
                time: time,
                latitude: 30 + (north + random.next(within: positionNoise)) / 111_195,
                longitude: -40 + (east + random.next(within: positionNoise)) / (111_195 * cos(30 * .pi / 180)),
                altitude: height + random.next(within: altitudeNoise),
                accuracy: 5, altitudeAccuracy: 3
            ))
        }

        record()
        for (index, leg) in legs.enumerated() {
            var left = leg.meters
            while left > 1e-6 {
                let moved = min(leg.speed, left)
                let seconds = moved / leg.speed
                north += moved * cos(heading)
                east += moved * sin(heading)
                heading += turn * seconds * .pi / 180
                height += moved * leg.grade
                total += moved
                left -= moved
                run.distance.append(Measured(start: time, end: time + seconds, amount: moved))
                run.energy.append(Measured(start: time, end: time + seconds, amount: leg.burn * seconds / 60))
                run.heartRate.append(HeartRateSample(time: time + seconds / 2, bpm: leg.bpm))
                time += seconds
                record()
            }
            if let rest = restAfterLeg[index] {
                let end = time + rest
                while time + 1 < end {
                    time += 1
                    record()
                }
                time = end
                record()
            }
            if let rest = pauseAfterLeg[index] {
                run.pauses.append(Span(start: time, end: time + rest))
                time += rest
                record()
            }
        }
        run.elapsed = time
        run.totalDistance = total
        return run
    }
}

/// The same "random" numbers every time.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next(within size: Double) -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (Double(state >> 33) / Double(UInt64(1) << 31) * 2 - 1) * size
    }
}
