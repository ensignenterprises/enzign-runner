import Foundation
@testable import RunnerCore

/// A way through a made-up town in the ocean, in meters east and north, with
/// hills at known places. Runs along it differ in pace, start and GPS error.
struct SyntheticCourse {
    typealias Corner = (east: Double, north: Double)

    let corners: [Corner]
    private let steps: [Double]
    let length: Double
    /// Where it goes up or down, in meters from the start. Flat elsewhere.
    var hills: [(from: Double, to: Double, grade: Double)]

    init(corners: [Corner], hills: [(from: Double, to: Double, grade: Double)] = []) {
        self.corners = corners
        self.hills = hills
        steps = zip(corners, corners.dropFirst()).map { hypot($1.east - $0.east, $1.north - $0.north) }
        length = steps.reduce(0, +)
    }

    var isLoop: Bool { corners[0] == corners[corners.count - 1] }

    /// The same way in the other direction. Uphill becomes downhill.
    var reversed: Self {
        let length = length
        return Self(corners: corners.reversed(), hills: hills.reversed().map { (length - $0.to, length - $0.from, -$0.grade) })
    }

    var thereAndBack: Self { Self(corners: corners + corners.dropLast().reversed(), hills: hills + reversed.hills.map { ($0.from + length, $0.to + length, $0.grade) }) }

    func laps(_ count: Int) -> Self {
        Self(
            corners: corners + (1..<count).flatMap { _ in corners.dropFirst() },
            hills: (0..<count).flatMap { lap in hills.map { ($0.from + Double(lap) * length, $0.to + Double(lap) * length, $0.grade) } }
        )
    }

    /// Goes around again after the end of a loop, and straight on otherwise.
    func place(at meters: Double) -> Corner {
        let steps = steps
        var left = isLoop && meters > length ? meters - length : meters
        if isLoop, left < 0 { left += length }
        var index = 0
        while left > steps[index], index < steps.count - 1 {
            left -= steps[index]
            index += 1
        }
        let share = left / steps[index], a = corners[index], b = corners[index + 1]
        return (a.east + (b.east - a.east) * share, a.north + (b.north - a.north) * share)
    }

    func height(at meters: Double) -> Double {
        100 + hills.reduce(0) { $0 + $1.grade * min(max(meters - $1.from, 0), $1.to - $1.from) }
    }

    func grade(at meters: Double) -> Double { hills.first { $0.from <= meters && meters < $0.to }?.grade ?? 0 }
}

/// How a phone gets its position wrong.
enum GPSError {
    case none
    /// A new error every second, up to this many meters each way.
    case jumpy(Double)
    /// An error that drifts like the real one: this many meters on average (the
    /// 68% that phones report), and mostly the same as 20 seconds before.
    case drifting(Double)
}

struct CourseRun {
    var course: SyntheticCourse
    /// Meters per second on flat ground.
    var speed = 3.0
    /// Changes the speed along the way. 1 is no change.
    var pacing: (Double) -> Double = { _ in 1 }
    /// Meters after the start of the course, and before or after its finish.
    var startsAt = 0.0
    var endsAt = 0.0
    var error = GPSError.none
    /// What the device adds to every meter it measures.
    var stretch = 1.0
    /// Seconds paused at a distance.
    var pause: (at: Double, seconds: Double)?
    /// Places with a red light, where the watch pauses for 25 seconds.
    var lights: [Double] = []
    /// Seconds of standing still while the clock runs.
    var rest: (at: Double, seconds: Double)?
    /// A part without GPS.
    var gap: (from: Double, to: Double)?
    var bpm = 150.0
    var seed: UInt64 = 1
    var startedAt = Date(timeIntervalSince1970: 1_800_000_000)
    var activity = Activity.run
    /// Meters of random error in the height.
    var heightError = 0.3

    /// Uphill is slower.
    func speed(at meters: Double) -> Double {
        speed * pacing(meters) * (course.grade(at: meters) > 0 ? 1 - 4 * course.grade(at: meters) : 1)
    }

    /// Seconds between two places on the course, without any error.
    func time(from: Double, to: Double) -> Double {
        var at = from, time = 0.0
        while at < to {
            let step = min(speed(at: at) * 0.1, to - at)
            time += step / speed(at: at)
            at += step
        }
        return time
    }

    func recording() -> RunRecording {
        var random = SeededRandom(seed: seed &* 7919 &+ 13)
        for _ in 0..<4 { _ = random.next(within: 1) }
        /// The middle of a bell curve, from adding up even ones.
        func bell() -> Double { (0..<12).reduce(0) { sum, _ in sum + random.next(within: 0.5) } }
        var run = RunRecording(activity: activity, startedAt: startedAt, elapsed: 0)
        var at = startsAt, time = 0.0, total = 0.0, hasRested = false
        var pauses = (lights.map { (at: $0, seconds: 25.0) } + [pause].compactMap { $0 }).sorted { $0.at < $1.at }
        var drift: (Double, Double)?

        func record() {
            var error = (0.0, 0.0)
            switch self.error {
            case .none: break
            case .jumpy(let size): error = (random.next(within: size), random.next(within: size))
            case .drifting(let size):
                let spread = size / 1.51, keeps = exp(-1 / 20.0), adds = (1 - keeps * keeps).squareRoot()
                let old = drift ?? (bell() * spread, bell() * spread)
                error = (old.0 * keeps + bell() * spread * adds, old.1 * keeps + bell() * spread * adds)
                drift = error
            }
            if let gap, gap.from < at, at < gap.to { return }
            let place = course.place(at: at)
            run.route.append(RoutePoint(
                time: time,
                latitude: 30 + (place.north + error.1) / 111_195,
                longitude: -40 + (place.east + error.0) / (111_195 * cos(30 * .pi / 180)),
                altitude: course.height(at: at) + random.next(within: heightError), accuracy: 5, altitudeAccuracy: 3
            ))
        }

        record()
        let end = course.length + endsAt
        while at < end - 1e-6 {
            if let pause = pauses.first, at >= pause.at {
                run.pauses.append(Span(start: time, end: time + pause.seconds))
                time += pause.seconds
                pauses.removeFirst()
                record()
            }
            if let rest, !hasRested, at >= rest.at {
                for _ in 0..<Int(rest.seconds) {
                    run.distance.append(Measured(start: time, end: time + 1, amount: 0))
                    time += 1
                    record()
                }
                hasRested = true
            }
            let speed = speed(at: at), moved = min(speed, end - at), seconds = moved / speed
            at += moved
            total += moved * stretch
            run.distance.append(Measured(start: time, end: time + seconds, amount: moved * stretch))
            run.heartRate.append(HeartRateSample(time: time + seconds / 2, bpm: bpm))
            time += seconds
            record()
        }
        run.elapsed = time
        run.totalDistance = total
        return run
    }

    func trace() -> RunTrace? {
        let recording = recording(), run = RunAnalysis(recording)
        return RouteTrack(recording, run).flatMap { RunTrace($0, run) }
    }
}

extension SyntheticCourse {
    /// Blocks of a town: 4.8 km around, with one hill of 600 m at 5%.
    static let loop = Self(
        corners: [(0, 0), (0, 700), (300, 900), (900, 900), (1300, 700), (1300, 100), (1000, -200), (400, -200), (0, 0)],
        hills: [(900, 1500, 0.05), (2600, 3200, -0.05)]
    )
    /// 2.5 km one way, with a bend.
    static let road = Self(corners: [(0, 0), (800, 200), (1500, 900), (1700, 1800)], hills: [(500, 1100, 0.04)])
}

/// Puts runs through the same steps as the app does, without a disk.
struct CourseHistory {
    private(set) var history = RunHistory()
    private(set) var traces: [UUID: RunTrace] = [:]
    private(set) var recordings: [UUID: RunRecording] = [:]
    var choices = RunChoices()
    var found = FoundPlaces()

    init(_ runs: [CourseRun] = []) throws {
        for run in runs { try add(run) }
    }

    /// Adds it a day after the one before, unless it has a date of its own.
    @discardableResult
    mutating func add(_ run: CourseRun, id: UUID = UUID()) throws -> HealthRun {
        var recording = run.recording()
        if let last = history.all.first, recording.startedAt <= last.startedAt { recording.startedAt = last.startedAt + 86_400 }
        let listed = HealthRun(
            id: id, activity: recording.activity, startedAt: recording.startedAt, time: recording.elapsed,
            distance: recording.totalDistance, weather: Weather(temperature: 12, humidity: nil)
        )
        let parts = RunSummary.make(listed, from: recording, key: nil, version: 1, at: recording.startedAt + 3600)
        history.all.insert(listed, at: 0)
        history.runs = history.all
        history.summaries[id] = parts.summary
        history.revision += 1
        traces[id] = parts.trace
        recordings[id] = recording
        return listed
    }

    mutating func setRuns(_ all: [(HealthRun, RunSummary)]) {
        history.all = all.map(\.0)
        history.runs = history.all
        history.summaries = Dictionary(uniqueKeysWithValues: all.map { ($0.0.id, $0.1) })
    }

    mutating func remove(_ id: UUID) {
        history.all.removeAll { $0.id == id }
        history.runs = history.all
        history.summaries[id] = nil
    }

    mutating func places() throws -> MyPlaces {
        let traces = traces
        _ = try found.update(with: history) { traces[$0] }
        return MyPlaces(found, history: history, choices: choices)
    }

    mutating func findings() throws -> Findings {
        Findings(history, places: try places(), records: history.records(choices), choices: choices)
    }
}
