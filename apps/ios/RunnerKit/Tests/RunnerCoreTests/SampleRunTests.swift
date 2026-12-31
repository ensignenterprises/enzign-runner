import Foundation
import Testing
@testable import RunnerCore

/// The Android app must give the same numbers for the runs in `testdata`, and
/// its tests read the same two files. See `testdata/README.md`.
@Suite struct SampleRunTests {
    private static let root = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }

    @Test func theAnalysisMatchesTheSampleFile() throws {
        try compare("analysis.json") { try $0.results() }
    }

    /// What a friend gets with a map, down to the last place of the line.
    @Test func whatIsSharedMatchesTheSampleFile() throws {
        try compare("shared.json") { try $0.shared() }
    }

    private func compare(_ name: String, _ make: (SampleRun) throws -> [String: Any]) throws {
        let samples = Self.root.appendingPathComponent("testdata")
        let runs = try JSONDecoder().decode([String: SampleRun].self, from: Data(contentsOf: samples.appendingPathComponent("runs.json")))
        let found = try runs.mapValues(make)
        let expected = try? JSONSerialization.jsonObject(with: Data(contentsOf: samples.appendingPathComponent(name)))
        let differences = Self.differences(found, expected ?? [:], at: "")
        guard !differences.isEmpty else { return }

        let out = Self.root.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: found, options: [.prettyPrinted, .sortedKeys])
            .write(to: out.appendingPathComponent(name))
        Issue.record("The new numbers are in out/\(name). \(differences.prefix(10).joined(separator: "\n"))")
    }

    private static func differences(_ found: Any, _ expected: Any, at path: String) -> [String] {
        switch (found, expected) {
        case (let a as [String: Any], let b as [String: Any]):
            return Set(a.keys).union(b.keys).sorted().flatMap { key -> [String] in
                guard let x = a[key], let y = b[key] else { return ["\(path)/\(key) is only in one"] }
                return differences(x, y, at: "\(path)/\(key)")
            }
        case (let a as [Any], let b as [Any]):
            guard a.count == b.count else { return ["\(path) has \(a.count) items, not \(b.count)"] }
            return zip(a, b).enumerated().flatMap { differences($1.0, $1.1, at: "\(path)/\($0)") }
        case (let a as String, let b as String):
            return a == b ? [] : ["\(path) is \(a), not \(b)"]
        case (let a as NSNumber, let b as NSNumber):
            return abs(a.doubleValue - b.doubleValue) <= 1e-5 ? [] : ["\(path) is \(a), not \(b)"]
        default:
            return ["\(path) is \(found), not \(expected)"]
        }
    }
}

private struct SampleRun: Decodable {
    struct Leg: Decodable { var meters, grade, speed, bpm, burn: Double }
    /// Readings that a sensor didn't make, in seconds from the start.
    struct Missing: Decodable {
        enum Sensor: String, Decodable { case route, distance, energy, heartRate, total }
        var what: Sensor
        var from, to: Double
    }

    var activity: Activity?
    var legs: [Leg]
    var pauseAfterLeg, restAfterLeg: [String: Double]?
    var altitudeNoise, positionNoise, turn, barometerAccuracy, bodyMass: Double?
    var missing: [Missing]?

    private func recording() -> RunRecording {
        func byLeg(_ rests: [String: Double]?) -> [Int: Double] {
            Dictionary(uniqueKeysWithValues: (rests ?? [:]).map { (Int($0)!, $1) })
        }
        var run = SyntheticRun(
            activity: activity ?? .run,
            legs: legs.map { .init(meters: $0.meters, grade: $0.grade, speed: $0.speed, bpm: $0.bpm, burn: $0.burn) },
            pauseAfterLeg: byLeg(pauseAfterLeg), restAfterLeg: byLeg(restAfterLeg),
            altitudeNoise: altitudeNoise ?? 0, positionNoise: positionNoise ?? 0, turn: turn ?? 0
        ).recording()
        run.barometerAccuracy = barometerAccuracy
        for gap in missing ?? [] {
            let times = gap.from..<gap.to
            switch gap.what {
            case .route: run.route.removeAll { times.contains($0.time) }
            case .distance: run.distance.removeAll { times.contains($0.span.start) }
            case .energy: run.energy.removeAll { times.contains($0.span.start) }
            case .heartRate: run.heartRate.removeAll { times.contains($0.time) }
            case .total: run.totalDistance = nil
            }
        }
        return run
    }

    func shared() throws -> [String: Any] {
        let recording = recording(), run = RunAnalysis(recording), id = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000000"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let outing = try #require(SharedOuting.make(
            recording, run, choice: ShareChoice(flyover: true, heartRate: true), by: .init(id: id, name: "Theo"), id: id, key: PrivacyKey(value: 7), calendar: calendar
        ))
        return try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(outing)) as? [String: Any])
    }

    func results() throws -> [String: Any] {
        let recording = recording(), run = RunAnalysis(recording, bodyMass: bodyMass)
        let recorder = try Self.recorder(recording), recorded = RunAnalysis(recorder.recording()).total
        func splits(_ length: Double) -> [[String: Any]] {
            run.splits(every: length).map { ["number": $0.number, "isFull": $0.isFull ? "yes" : "no", "stretch": Self.values($0.stretch)] }
        }
        var results: [String: Any] = [
            "total": Self.values(run.total),
            "recorder": Self.numbers([
                "distance": recorder.distance, "time": recorder.measuredTime, "climb": recorder.climb,
                "savedGain": recorded.gain, "savedMovingTime": recorded.movingTime,
            ]),
            "sections": run.sections.map { ["terrain": $0.terrain.rawValue, "stretch": Self.values($0.stretch)] as [String: Any] },
            "terrain": run.terrain.map { total -> [String: Any] in
                var values: [String: Any] = Self.numbers([
                    "distance": total.distance, "time": total.time, "movingTime": total.movingTime, "speed": total.speed,
                    "averageHeartRate": total.averageHeartRate, "energy": total.energy,
                ])
                values["terrain"] = total.terrain.rawValue
                return values
            },
            "kilometers": splits(1000),
            "miles": splits(1609.344),
            "pointCount": run.points.count,
            // One every 300 m to see where a difference is, and the sums to miss none in between.
            "points": stride(from: 0, to: run.points.count, by: 30).map { Self.numbers(Self.values(run.points[$0])) },
            "pointSums": Self.numbers(run.points.map(Self.values).reduce(into: Self.noPoint) { sums, point in
                for (name, value) in point { sums[name] = (sums[name]! ?? 0) + (value ?? 0) }
            }),
            "energySource": run.energySource.map { $0 == .recorded ? "recorded" : "estimated" } ?? "none",
        ]
        results.merge(Self.numbers(["highest": run.highest])) { $1 }
        return results
    }

    /// The same run through the recorder, as if the phone had measured it.
    private static func recorder(_ run: RunRecording) throws -> RunRecorder {
        var events: [(time: Double, event: RunRecorder.Event)] = run.route.map { ($0.time, .location($0)) }
        if run.barometerAccuracy != nil {
            events += run.route.map { ($0.time, .height($0.altitude - run.route[0].altitude, session: 0, time: $0.time)) }
        }
        for pause in run.pauses {
            events += [(pause.start, .paused(time: pause.start)), (pause.end, .resumed(time: pause.end))]
        }
        let sorted = events.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }
        return try #require(RunRecorder(
            [.started(run.activity, at: run.startedAt)] + sorted.map(\.element.event) + [.finished(time: run.elapsed)]
        ))
    }

    private static let noPoint: [String: Double?] = [
        "distance": 0, "time": 0, "speed": 0, "altitude": 0, "grade": 0, "heartRate": 0, "energyRate": 0,
    ]

    private static func values(_ point: ChartPoint) -> [String: Double?] {
        [
            "distance": point.distance, "time": point.time, "speed": point.speed, "altitude": point.altitude,
            "grade": point.grade, "heartRate": point.heartRate, "energyRate": point.energyRate,
        ]
    }

    private static func values(_ part: Stretch) -> [String: Any] {
        numbers([
            "start": part.start, "end": part.end, "time": part.time, "movingTime": part.movingTime, "speed": part.speed,
            "averageHeartRate": part.averageHeartRate, "maxHeartRate": part.maxHeartRate, "energy": part.energy,
            "gain": part.gain, "loss": part.loss, "grade": part.grade, "flatDistance": part.flatDistance, "flatSpeed": part.flatSpeed,
        ])
    }

    /// Leaves out what is missing, and rounds so the file stays readable.
    private static func numbers(_ values: [String: Double?]) -> [String: Any] {
        values.compactMapValues { $0.map { ($0 * 1e6).rounded() / 1e6 } }
    }
}
