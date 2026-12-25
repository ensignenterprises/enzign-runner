#if DEBUG
import Foundation
import RunnerCore
import RunnerHealth

/// Made-up runs in Central Park, for UI tests and screenshots.
struct SampleRunSource: RunSource {
    private struct Leg {
        let meters, grade, speed, bpm, burn: Double
        /// Seconds standing still at the end.
        var rest = 0.0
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
        Leg(meters: 3600, grade: 0.11, speed: 0.85, bpm: 134, burn: 8, rest: 300),
        Leg(meters: 2400, grade: 0.11, speed: 0.85, bpm: 134, burn: 8, rest: 600),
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
            Self.record(.run, Self.hilly, along: .long, startedAt: now - 3600),
            Self.record(.hike, Self.mountain, along: .winding, startedAt: now - 1.2 * day),
            Self.record(.run, Array(Self.hilly.prefix(4)), along: .short, startedAt: now - 2.1 * day),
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

    func everyRun() async throws -> (runs: [HealthRun], isComplete: Bool) {
        (try await runs(before: nil, limit: .max), true)
    }

    func recording(of id: UUID) async throws -> RunRecording {
        guard let sample = samples.first(where: { $0.id == id }) else { throw HealthRunStore.Failure.runNotFound }
        return sample.recording
    }

    func movement(of id: UUID) async throws -> RunRecording { try await recording(of: id) }
    func routeOnly(of id: UUID) async throws -> RunRecording { try await recording(of: id) }

    private static func record(_ activity: Activity, _ legs: [Leg], along loop: SampleLoop, startedAt: Double) -> RunRecording {
        var run = RunRecording(activity: activity, startedAt: Date(timeIntervalSince1970: startedAt), elapsed: 0)
        let length = legs.reduce(0) { $0 + $1.meters }
        var time = 0.0, height = 40.0, total = 0.0, speed = legs[0].speed, bpm = 118.0

        /// One second at a place, with everything but the distance.
        func record(burn: Double) {
            let place = loop.place(at: total / length)
            run.route.append(RoutePoint(
                time: time, latitude: place.latitude, longitude: place.longitude,
                altitude: height, accuracy: 5, altitudeAccuracy: 3
            ))
            run.energy.append(Measured(start: time, end: time + 1, amount: burn / 60))
            if Int(time) % 5 == 0 { run.heartRate.append(HeartRateSample(time: time, bpm: bpm + 1.5 * sin(time / 11))) }
        }

        for leg in legs {
            let end = total + leg.meters
            while total < end {
                speed += (leg.speed - speed) * 0.05
                bpm += (leg.bpm - bpm) * 0.012
                let pace = speed + 0.12 * sin(time / 23) + 0.07 * sin(time / 7)
                height += pace * leg.grade
                total += pace
                record(burn: leg.burn)
                run.distance.append(Measured(start: time, end: time + 1, amount: pace))
                time += 1
            }
            for _ in 0..<Int(leg.rest) {
                bpm += (82 - bpm) * 0.012
                record(burn: 1.5)
                time += 1
            }
        }
        run.elapsed = time
        run.totalDistance = total
        run.weather = Weather(temperature: 12, humidity: 0.61, condition: activity == .hike ? .cloudy : nil)
        return run
    }
}

/// A smooth loop through a few corners. They are meters along the park, from
/// south to north, and across it, from west to east.
private struct SampleLoop {
    static let long = SampleLoop([
        (-1000, -370), (-700, -330), (-400, -375), (0, -355), (300, -375), (700, -370), (1000, -340), (1250, -300),
        (1450, -180), (1500, 20), (1430, 200), (1250, 310), (1000, 300), (700, 355), (350, 365), (50, 350),
        (-300, 300), (-650, 330), (-1000, 280), (-1300, 310), (-1600, 250), (-1800, 120), (-1870, -60),
        (-1790, -230), (-1550, -320), (-1250, -310),
    ])
    static let short = SampleLoop([
        (-1000, -370), (-700, -330), (-450, -350), (-330, -200), (-300, 50), (-380, 250), (-650, 330), (-1000, 280),
        (-1300, 310), (-1600, 250), (-1800, 120), (-1870, -60), (-1790, -230), (-1550, -320), (-1250, -310),
    ])
    static let winding = SampleLoop([
        (-450, 60), (-600, 150), (-900, 110), (-1250, 140), (-1550, 60), (-1750, -80), (-1700, -260), (-1450, -330),
        (-1100, -370), (-700, -340), (-300, -370), (100, -355), (500, -375), (900, -350), (1050, -250), (1120, -60),
        (1230, 60), (1330, -60), (1300, -230), (1400, -340), (1650, -350), (1850, -250), (1900, -50), (1800, 100),
        (1600, 60), (1480, 170), (1500, 310), (1250, 330), (950, 320), (600, 360), (250, 365), (-50, 340),
        (-350, 300), (-700, 340), (-1050, 290), (-1350, 320), (-1600, 240), (-1500, 100), (-1200, 220), (-900, 230),
        (-600, 250),
    ])

    private typealias Point = (along: Double, across: Double)
    private let points: [Point]
    /// Meters from the start to each point.
    private let distances: [Double]

    private init(_ corners: [Point]) {
        var points: [Point] = []
        for index in corners.indices {
            let near = (-1...2).map { corners[(index + $0 + corners.count) % corners.count] }
            for step in 0..<20 {
                let t = Double(step) / 20
                points.append((
                    Self.curve(near.map(\.along), at: t), Self.curve(near.map(\.across), at: t)
                ))
            }
        }
        points.append(corners[0])
        var distances = [0.0]
        for (a, b) in zip(points, points.dropFirst()) {
            distances.append(distances[distances.count - 1] + hypot(b.along - a.along, b.across - a.across))
        }
        self.points = points
        self.distances = distances
    }

    /// Between the middle two of four values (Catmull-Rom).
    private static func curve(_ value: [Double], at t: Double) -> Double {
        let bend = 2 * value[0] - 5 * value[1] + 4 * value[2] - value[3]
        let twist = 3 * value[1] - value[0] - 3 * value[2] + value[3]
        return value[1] + t * (value[2] - value[0] + t * (bend + t * twist)) / 2
    }

    /// The place after a share of the loop, from 0 to 1.
    func place(at share: Double) -> (latitude: Double, longitude: Double) {
        let target = min(max(share, 0), 1) * distances[distances.count - 1]
        let next = max(1, distances.firstIndex { $0 >= target } ?? distances.count - 1)
        let part = (target - distances[next - 1]) / (distances[next] - distances[next - 1])
        let along = points[next - 1].along + (points[next].along - points[next - 1].along) * part
        let across = points[next - 1].across + (points[next].across - points[next - 1].across) * part
        // The park points 29 degrees east of north.
        let turn = 29 * Double.pi / 180
        return (
            40.7825 + (along * cos(turn) - across * sin(turn)) / 111_195,
            -73.9656 + (along * sin(turn) + across * cos(turn)) / 84_200
        )
    }
}
#endif
