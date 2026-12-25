#if DEBUG
import Foundation
import RunnerCore
import RunnerHealth

/// Made-up runs in the middle of the ocean, for UI tests and screenshots.
struct SampleRunSource: RunSource {
    private struct Leg {
        let meters, grade, speed, bpm, burn: Double
    }

    private static let hilly = [
        Leg(meters: 1200, grade: 0, speed: 3.05, bpm: 142, burn: 11.2),
        Leg(meters: 900, grade: 0.045, speed: 2.55, bpm: 163, burn: 13.6),
        Leg(meters: 700, grade: -0.038, speed: 3.55, bpm: 154, burn: 10.4),
        Leg(meters: 1600, grade: 0, speed: 3.15, bpm: 152, burn: 11.8),
        Leg(meters: 650, grade: 0.06, speed: 2.3, bpm: 171, burn: 14.2),
        Leg(meters: 1100, grade: -0.035, speed: 3.6, bpm: 156, burn: 10.6),
        Leg(meters: 1900, grade: 0, speed: 3.2, bpm: 158, burn: 11.9),
    ]
    private static let mountain = [
        Leg(meters: 6000, grade: 0.11, speed: 0.85, bpm: 134, burn: 8),
        Leg(meters: 6000, grade: -0.11, speed: 1.15, bpm: 112, burn: 5.5),
    ]

    private struct Sample {
        let id: UUID
        let recording: RunRecording
    }

    private let samples: [Sample]

    init() {
        let day = 86_400.0, now = Date.now.timeIntervalSince1970
        let made = [
            Self.record(.run, Self.hilly, startedAt: now - 3600, turn: 0.137),
            Self.record(.hike, Self.mountain, startedAt: now - 1.2 * day, turn: 0.027),
            Self.record(.run, Array(Self.hilly.prefix(4)), startedAt: now - 2.1 * day, turn: 0.25),
        ]
        samples = made.map { Sample(id: UUID(), recording: $0) }
    }

    func needsAccess() async throws -> Bool { false }
    func requestAccess() async throws {}

    func runs(before date: Date?, limit: Int) async throws -> [HealthRun] {
        samples.filter { sample in date.map { sample.recording.startedAt < $0 } ?? true }.prefix(limit).map {
            HealthRun(
                id: $0.id, activity: $0.recording.activity, startedAt: $0.recording.startedAt,
                time: $0.recording.elapsed, distance: $0.recording.totalDistance, weather: $0.recording.weather
            )
        }
    }

    func recording(of id: UUID) async throws -> RunRecording {
        guard let sample = samples.first(where: { $0.id == id }) else { throw HealthRunStore.Failure.runNotFound }
        return sample.recording
    }

    func routeOnly(of id: UUID) async throws -> RunRecording { try await recording(of: id) }

    private static func record(_ activity: Activity, _ legs: [Leg], startedAt: Double, turn: Double) -> RunRecording {
        var run = RunRecording(activity: activity, startedAt: Date(timeIntervalSince1970: startedAt), elapsed: 0)
        var time = 0.0, height = 120.0, north = 0.0, east = 0.0, heading = 0.0, total = 0.0
        var speed = legs[0].speed, bpm = 118.0
        for leg in legs {
            let end = total + leg.meters
            while total < end {
                speed += (leg.speed - speed) * 0.05
                bpm += (leg.bpm - bpm) * 0.012
                let pace = speed + 0.12 * sin(time / 23) + 0.07 * sin(time / 7)
                heading += (turn + 0.6 * sin(time / 140)) * .pi / 180
                north += pace * cos(heading)
                east += pace * sin(heading)
                height += pace * leg.grade
                total += pace
                run.route.append(RoutePoint(
                    time: time, latitude: 30 + north / 111_195, longitude: -40 + east / 96_300,
                    altitude: height, accuracy: 5, altitudeAccuracy: 3
                ))
                run.distance.append(Measured(start: time, end: time + 1, amount: pace))
                run.energy.append(Measured(start: time, end: time + 1, amount: leg.burn / 60))
                if Int(time) % 5 == 0 { run.heartRate.append(HeartRateSample(time: time, bpm: bpm + 1.5 * sin(time / 11))) }
                time += 1
            }
        }
        run.elapsed = time
        run.totalDistance = total
        run.weather = Weather(temperature: 12, humidity: 0.61, condition: activity == .hike ? .cloudy : nil)
        return run
    }
}
#endif
