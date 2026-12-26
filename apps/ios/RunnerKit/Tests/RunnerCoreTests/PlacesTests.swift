import Foundation
import Testing
@testable import RunnerCore

private let loop = SyntheticCourse.loop, road = SyntheticCourse.road

@Suite struct PlacesTests {
    /// Mostly one loop, sometimes the other way around, and a road with a hill
    /// of its own.
    private func usual(_ count: Int = 6) throws -> CourseHistory {
        try CourseHistory((0..<count).flatMap { index -> [CourseRun] in
            let seed = UInt64(10 * index), speed = 2.8 + 0.05 * Double(index)
            return [
                CourseRun(course: loop, speed: speed, startsAt: Double(index % 3) * 20, endsAt: Double(index % 3) * 20, error: .drifting(5), seed: seed),
                CourseRun(course: loop.reversed, speed: speed, error: .drifting(5), seed: seed + 1),
                CourseRun(course: road, speed: speed, error: .drifting(5), seed: seed + 2),
            ]
        })
    }

    @Test func findsRoutesAndHills() throws {
        var runs = try usual(), places = try runs.places()
        #expect(places.routes.map(\.attempts.count) == [6, 6, 6])
        // Both ways around have a hill: one up the first side, one up the other.
        #expect(places.hills.map(\.attempts.count) == [6, 6, 6])
        #expect(places.routes.allSatisfy { $0.outline != nil && $0.name == nil && $0.removed.isEmpty })
        let newest = runs.history.runs[2], route = try #require(places.route(of: newest.id))
        #expect(route.attempts.latest.run == newest.id && abs((route.meters ?? 0) - loop.length) < 1)
        #expect(places.hills(of: newest.id).count == 1)
        // The one that runs it is what the run's own page shows.
        let shown = RunAnalysis(try #require(runs.recordings[newest.id])).total.time
        #expect(route.attempts.latest.time == shown.rounded())
        #expect(route.attempts.latest.temperature == 12 && route.attempts.latest.heartRate == 150)

        let alone = try runs.add(CourseRun(course: SyntheticCourse(corners: [(5000, 0), (5000, 4000)])))
        places = try runs.places()
        #expect(places.routes.count == 3 && places.route(of: alone.id) == nil && places.hills(of: alone.id).isEmpty)
    }

    /// The hill shows up on every route that goes over it.
    @Test func aHillIsSharedByRoutes() throws {
        let over = SyntheticCourse(corners: [(-600, 100), (0, 700), (300, 900), (900, 900), (1300, 700), (1700, 1300)], hills: [(1050, 1650, 0.05)])
        var runs = try CourseHistory([CourseRun(course: loop), CourseRun(course: over), CourseRun(course: loop, seed: 2), CourseRun(course: over, seed: 3)])
        let places = try runs.places()
        #expect(places.routes.map(\.attempts.count) == [2, 2])
        #expect(places.hills.map(\.attempts.count) == [4])
    }

    @Test func aHillNeedsThreeCleanRuns() throws {
        var runs = try CourseHistory([CourseRun(course: loop.laps(3)), CourseRun(course: loop, pause: (1200, 30)), CourseRun(course: loop)])
        // Three times in one run is still one run.
        #expect(try runs.places().hills.isEmpty)
        try runs.add(CourseRun(course: loop, seed: 4))
        #expect(try runs.places().hills.map(\.attempts.count) == [3])
    }

    /// Up and down one hill again and again, turning around somewhere else each time.
    static func repeats(_ laps: Int, seed: UInt64, error: GPSError, past: Double = 0) -> CourseRun {
        var random = SeededRandom(seed: seed), corners: [SyntheticCourse.Corner] = [(-400, 0)], hills: [(Double, Double, Double)] = [], at = 400.0
        for _ in 0..<laps {
            let top = 500 + past + random.next(within: 8), foot = random.next(within: 8)
            corners += [(top, 0), (foot, 0)]
            // From the last foot, which is close to zero.
            hills += [(at, at + 500, 0.06), (at + 500 + 2 * past, at + 1000 + 2 * past, -0.06)]
            at += 2 * (500 + past)
        }
        corners.append((-400, 0))
        return CourseRun(course: SyntheticCourse(corners: corners, hills: hills), error: error, seed: seed)
    }

    @Test(arguments: [GPSError.drifting(3), .drifting(5), .drifting(7)]) func hillRepeatsAreOneHill(error: GPSError) throws {
        for turn in 0..<UInt64(4) {
            var runs = try CourseHistory((0..<8).map { Self.repeats(5, seed: 20 * turn + $0, error: error) })
            let hills = try runs.places().hills
            #expect(hills.map(\.attempts.count) == [8], "\(turn): \(hills.map { ($0.meters, $0.attempts.count) })")
        }
    }

    /// Out and back, turning around a bit after the top.
    @Test func turningPastTheTopIsTheSameHill() throws {
        for turn in 0..<UInt64(4) {
            var runs = try CourseHistory((0..<9).map { Self.repeats(1, seed: 20 * turn + $0, error: .drifting(5), past: 45 + Double($0 % 3) * 15) })
            let hills = try runs.places().hills
            #expect(hills.map(\.attempts.count) == [9], "\(turn): \(hills.map { ($0.meters, $0.attempts.count) })")
        }
    }

    private static let longHill: [(from: Double, to: Double, grade: Double)] = [(500, 1500, 0.05)]
    private static let wholeHill = SyntheticCourse(corners: [(0, 0), (2500, 0)], hills: longHill)

    /// Which runs came first doesn't decide which hills there are.
    @Test(arguments: [0, 5, 10]) func aShortClimbDoesntHideTheWholeHill(at place: Int) throws {
        let turnsOff = SyntheticCourse(corners: [(0, 0), (950, 0), (950, -1500)], hills: [(500, 950, 0.05)])
        var all = (0..<10).map { CourseRun(course: Self.wholeHill, error: .drifting(5), seed: UInt64($0)) }
        all.insert(CourseRun(course: turnsOff, error: .drifting(5), seed: 77), at: place)
        var runs = try CourseHistory(all)
        let hills = try runs.places().hills
        #expect(hills.map(\.attempts.count) == [10] && abs((hills.first?.meters ?? 0) - 1000) < 60, "\(hills.map { ($0.meters, $0.attempts.count) })")
    }

    /// All the stops are in one half, which must not shift the rest.
    @Test func trafficLightsDontHideARoute() throws {
        let way = SyntheticCourse(corners: [(0, 0), (3000, 0), (3000, 3000), (0, 3000)]), lights = stride(from: 60.0, to: 4400, by: 60).map { $0 }
        var runs = try CourseHistory([CourseRun(course: way, error: .drifting(5)), CourseRun(course: way, error: .drifting(5), lights: lights, seed: 2)])
        #expect(try runs.places().routes.map(\.attempts.count) == [2])
    }

    @Test func hikesAndRunsDontRace() throws {
        var runs = try CourseHistory([CourseRun(course: loop), CourseRun(course: loop, speed: 1.2, activity: .hike)])
        #expect(try runs.places().routes.isEmpty)
    }

    // MARK: Kept

    @Test func comparesOnlyNewRuns() throws {
        var runs = try usual()
        let first = try runs.places()
        var reads: [UUID] = []
        let traces = runs.traces
        func update() throws { _ = try runs.found.update(with: runs.history) { reads.append($0); return traces[$0] } }
        try update()
        #expect(reads.isEmpty && MyPlaces(runs.found, history: runs.history, choices: RunChoices()) == first)

        let new = try runs.add(CourseRun(course: loop, error: .drifting(5), seed: 77))
        _ = try runs.found.update(with: runs.history) { [traces = runs.traces] in reads.append($0); return traces[$0] }
        // Itself, and the first run of the one route it may be.
        #expect(reads.count == 2 && reads[0] == new.id)
        #expect(MyPlaces(runs.found, history: runs.history, choices: RunChoices()).routes[0].attempts.count == 7)
    }

    @Test func aRunCanGoAway() throws {
        var runs = try usual(), before = try runs.places()
        // The first runs fixed the routes and the lines on the hills.
        for run in runs.history.runs.suffix(3) { runs.remove(run.id) }
        var after = try runs.places()
        #expect(after.routes.map(\.attempts.count) == [5, 5, 5] && after.hills.map(\.attempts.count) == [5, 5, 5])
        before = after
        for run in runs.history.runs.prefix(3) { runs.remove(run.id) }
        after = try runs.places()
        #expect(after.routes.map(\.attempts.count) == [4, 4, 4] && Set(after.routes.map(\.id)) == Set(before.routes.map(\.id)))
    }

    @Test func stoppingLosesNothing() throws {
        struct Locked: Error {}
        var runs = try usual()
        _ = try runs.places()
        for run in runs.history.runs.suffix(3) { runs.remove(run.id) }
        let traces = runs.traces
        var left = 2
        while true {
            do {
                _ = try runs.found.update(with: runs.history) { id in
                    left -= 1
                    if left < 0 { throw Locked() }
                    return traces[id]
                }
                break
            } catch { left = 30 }
        }
        #expect(try runs.places().routes.map(\.attempts.count) == [5, 5, 5])
        #expect(try runs.places().hills.map(\.attempts.count) == [5, 5, 5])
    }

    /// The new run is known by then, but not yet where it belongs.
    @Test func stoppingWhileAddingARunLosesNothing() throws {
        struct Locked: Error {}
        var runs = try CourseHistory((0..<5).map { CourseRun(course: loop, error: .drifting(5), seed: $0) })
        _ = try runs.places()
        let new = try runs.add(CourseRun(course: loop, error: .drifting(5), seed: 9))
        let traces = runs.traces
        #expect(throws: Locked.self) {
            try runs.found.update(with: runs.history) { id in
                guard id == new.id else { throw Locked() }
                return traces[id]
            }
        }
        let places = try runs.places()
        #expect(places.route(of: new.id)?.attempts.count == 6 && places.hills(of: new.id).map(\.attempts.count) == [6])
    }

    @Test func aNewHillIsTriedAgainAfterStopping() throws {
        struct Locked: Error {}
        // Just too gentle to count, until the last run measures a bit more.
        var gentle = loop
        gentle.hills = [(900, 1500, 0.027)]
        var runs = try CourseHistory((0..<4).map { CourseRun(course: gentle, seed: $0) })
        #expect(try runs.places().hills.isEmpty)
        let before = runs.found
        try runs.add(CourseRun(course: loop, seed: 9))
        let traces = runs.traces
        for allowed in 0..<6 {
            var left = allowed
            runs.found = before
            _ = try? runs.found.update(with: runs.history) { id in
                left -= 1
                if left < 0 { throw Locked() }
                return traces[id]
            }
            let places = try runs.places()
            #expect(places.hills.map(\.attempts.count) == [5] && places.routes.map(\.attempts.count) == [5], "\(allowed)")
        }
    }

    @Test func aLostTraceIsAskedFor() throws {
        var runs = try usual(2)
        let traces = runs.traces, lost = runs.history.runs[0].id
        #expect(try runs.found.update(with: runs.history) { $0 == lost ? nil : traces[$0] } == [lost])
        #expect(MyPlaces(runs.found, history: runs.history, choices: RunChoices()).routes.count == 2)
        #expect(try runs.places().routes.count == 3)
    }

    // MARK: Choices

    @Test func aRunCanBeTakenOutAndPutBack() throws {
        var runs = try usual(), places = try runs.places()
        let route = try #require(places.route(of: runs.history.runs[2].id)), best = route.attempts.best
        let run = try #require(runs.history.run(best.run))
        runs.choices.take([run], outOfRoute: true)
        places = try runs.places()
        let left = try #require(places.route(route.id))
        #expect(left.attempts.count == 5 && left.removed == [best] && places.route(of: run.id) == nil)
        // It still climbed the hill.
        #expect(places.hills(of: run.id).count == 1)
        runs.choices.take([run], outOfRoute: false)
        #expect(try runs.places().route(route.id) == route && runs.choices == RunChoices())
    }

    @Test func aNameStaysWithTheRuns() throws {
        var runs = try usual(), places = try runs.places()
        let route = places.routes[0], hill = places.hills[0], other = places.hills[1]
        runs.choices.name(route, "  Park loop ")
        runs.choices.name(hill, "The wall")
        runs.choices.name(other, "Long drag")
        places = try runs.places()
        #expect(places.route(route.id)?.name == "Park loop" && places.routes.compactMap(\.name).count == 1)
        #expect(places.hill(hill.id)?.name == "The wall" && places.hill(other.id)?.name == "Long drag")

        // Found again from nothing and from other runs, with new ids.
        runs.found = FoundPlaces()
        for run in runs.history.runs.suffix(3) { runs.remove(run.id) }
        places = try runs.places()
        #expect(places.route(route.id) == nil)
        let again = try #require(places.routes.first { $0.name == "Park loop" })
        #expect(again.attempts.latest.run == route.attempts.latest.run)
        #expect(places.hills.first { $0.name == "The wall" }?.attempts.latest.run == hill.attempts.latest.run)

        runs.choices.name(again, "Home loop")
        #expect(try runs.places().routes.compactMap(\.name) == ["Home loop"])
        let renamed = try runs.places()
        runs.choices.name(renamed.routes.first { $0.name != nil } ?? again, " ")
        #expect(try runs.places().routes.allSatisfy { $0.name == nil })
    }

    /// The name was given to the first runs, and those can go.
    @Test(arguments: [true, false]) func aNameStaysWhenItsFirstRunsGo(areDeleted: Bool) throws {
        var runs = try CourseHistory((0..<3).map { CourseRun(course: loop, error: .drifting(5), seed: $0) }), places = try runs.places()
        runs.choices.name(places.routes[0], "Park")
        runs.choices.name(places.hills[0], "The wall")
        let first = runs.history.runs
        for seed in 3..<UInt64(8) { try runs.add(CourseRun(course: loop, error: .drifting(5), seed: seed)) }
        runs.choices.keepNames(of: try runs.places())
        for run in first {
            if areDeleted { runs.remove(run.id) } else { runs.choices.take([run], outOfRoute: true) }
        }
        places = try runs.places()
        #expect(places.routes.map(\.name) == ["Park"] && places.routes[0].attempts.count == 5)
        #expect(places.hills.map(\.name) == ["The wall"])
        // Nothing new, so nothing to save.
        let before = runs.choices
        runs.choices.keepNames(of: places)
        #expect(runs.choices == before)
    }

    /// While a longer hill is gone, its name can be on the shorter one. That
    /// must not make it stay there.
    @Test func aBorrowedNameGoesBack() throws {
        let joins = SyntheticCourse(corners: [(700, -1500), (700, 0), (2500, 0)], hills: [(1500, 2300, 0.05)])
        var runs = try CourseHistory((0..<9).map { CourseRun(course: $0 < 4 ? Self.wholeHill : joins, seed: UInt64($0)) })
        let hills = try runs.places().hills, whole = runs.history.runs.suffix(4)
        #expect(hills.map(\.attempts.count) == [9, 4])
        runs.choices.name(hills[1], "The long one")
        var fewer = runs
        for run in whole.prefix(2) { fewer.remove(run.id) }
        let left = try fewer.places()
        #expect(left.hills.count == 1)
        fewer.choices.keepNames(of: left)
        runs.choices = fewer.choices
        #expect(try runs.places().hills.map(\.name) == [nil, "The long one"])
    }

    /// A short hill inside a longer one, each with a name of its own.
    @Test func aNameGoesToTheRightOfTwoHills() throws {
        let joins = SyntheticCourse(corners: [(800, -1500), (800, 0), (2500, 0)], hills: [(1500, 2200, 0.05)])
        var runs = try CourseHistory((0..<8).map { CourseRun(course: $0 % 2 == 0 ? Self.wholeHill : joins, error: .drifting(5), seed: UInt64($0)) })
        var hills = try runs.places().hills
        #expect(hills.map(\.attempts.count) == [8, 4])
        runs.choices.name(hills[1], "The long one")
        hills = try runs.places().hills
        #expect(hills.map(\.name) == [nil, "The long one"])
        runs.choices.name(hills[0], "The short one")
        runs.choices.name(try runs.places().hills[1], "Longer")
        #expect(try runs.places().hills.map(\.name) == ["The short one", "Longer"])
    }

    @Test func aRunKeepsItsPlaceWhenHealthTakesItOver() throws {
        let id = UUID()
        var runs = try CourseHistory()
        let own = try runs.add(CourseRun(course: loop), id: id)
        try runs.add(CourseRun(course: loop, seed: 2))
        var places = try runs.places()
        runs.choices.name(places.routes[0], "Loop")
        runs.choices.take([runs.history.runs[0]], outOfRoute: true)

        let saved = HealthRun(id: UUID(), activity: .run, startedAt: own.startedAt, time: own.time, distance: own.distance, weather: nil, recordedID: id)
        var history = runs.history
        history.all[1] = saved
        history.runs = history.all
        history.summaries[saved.id] = history.summaries[id]
        history.summaries[id] = nil
        _ = try runs.found.update(with: history) { _ in Issue.record("It was read again"); return nil }
        places = MyPlaces(runs.found, history: history, choices: runs.choices)
        #expect(places.routes.map(\.name) == ["Loop"] && places.route(of: saved.id) != nil)
        #expect(places.routes[0].removed.count == 1)
    }

    @Test func choicesAreSaved() throws {
        var runs = try usual(3)
        let file = RunChoicesFile(url: FileManager.default.temporaryDirectory.appendingPathComponent("names-\(UUID().uuidString).json"))
        defer { try? FileManager.default.removeItem(at: file.url) }
        let places = try runs.places()
        runs.choices.name(places.routes[0], "Loop")
        runs.choices.name(places.hills[0], "Hill")
        runs.choices.take([runs.history.runs[0]], outOfRoute: true)
        try file.save(runs.choices)
        #expect(try file.load() == runs.choices)
    }

    // MARK: On disk

    @Test func theIndexKeepsWhatWasFound() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("places-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let made = try usual(3), recordings = made.recordings
        let runs = RunIndex(folder: folder.appendingPathComponent("Index"))
        let index = PlaceIndex(folder: folder.appendingPathComponent("Places"), runs: runs)
        #expect(await index.places() == FoundPlaces())
        await runs.update(with: made.history.all, isComplete: true)
        func build() async {
            await runs.build(hidingEndsWith: nil) { run in
                guard let recording = recordings[run.id] else { throw RunIndex.Unavailable() }
                return recording
            }
        }
        await build()
        let history = await runs.history(), found = await index.update(for: history)
        let places = MyPlaces(found, history: history, choices: RunChoices())
        #expect(places.routes.count == 3 && places.hills.count == 3)

        let again = PlaceIndex(folder: folder.appendingPathComponent("Places"), runs: runs)
        #expect(await again.places() == found)
        // Saved numbers don't change by going through the file.
        #expect(await again.update(for: history) == found)

        // A trace that is lost gets read again.
        let lost = made.history.all[0].id
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Index/\(lost.uuidString).trace"))
        let fresh = PlaceIndex(folder: folder.appendingPathComponent("New"), runs: runs)
        #expect(MyPlaces(await fresh.update(for: history), history: history, choices: RunChoices()).routes.count == 3)
        await build()
        #expect(MyPlaces(await fresh.update(for: await runs.history()), history: history, choices: RunChoices()).routes.map(\.attempts.count) == [3, 3, 3])

        // On the small map, the eye button hides where they start.
        let hidden = RunIndex(folder: folder.appendingPathComponent("Hidden"))
        await hidden.update(with: made.history.all, isComplete: true)
        await hidden.build(hidingEndsWith: PrivacyKey(value: 7)) { run in
            guard let recording = recordings[run.id] else { throw RunIndex.Unavailable() }
            return recording
        }
        for (attempt, isHill) in [(places.routes[0].attempts.best, false), (places.hills[0].attempts.best, true)] {
            let run = try #require(history.run(attempt.run)), door = try #require(recordings[run.id]?.route.first)
            func fromDoor(_ way: PlaceWay) -> Double {
                (way.whole + way.part).joined().map { $0.meters(toLatitude: door.latitude, longitude: door.longitude) }.min() ?? .infinity
            }
            let all = await hidden.way(of: attempt, by: run, isHill: isHill, hidingEnds: false)
            #expect(all.start != nil && all.start == all.part.first?.first && fromDoor(all) < 1)
            let shown = await hidden.way(of: attempt, by: run, isHill: isHill, hidingEnds: true)
            #expect(shown.start == nil && !shown.part.isEmpty && fromDoor(shown) >= 200)
        }

        // The two best can be raced without reading them from Health.
        let route = places.routes[0], race = route.attempts.bestRace
        let recording = try #require(recordings[race.run.run]), run = RunAnalysis(recording)
        let track = try #require(RouteTrack(recording, run))
        #expect(await index.race(run, on: track, against: race.rivals)?.rivals.count == 2)
    }

    // MARK: Speed

    @Test func aThousandRunsAreQuick() throws {
        var runs = try CourseHistory(), makers: [CourseRun] = []
        // Eight routes from one door, five recordings of each, again and again.
        for turn in 0..<8 {
            let angle = Double(turn) * .pi / 4
            func turned(_ course: SyntheticCourse) -> SyntheticCourse {
                SyntheticCourse(
                    corners: course.corners.map { ($0.east * cos(angle) - $0.north * sin(angle), $0.east * sin(angle) + $0.north * cos(angle)) },
                    hills: course.hills
                )
            }
            for seed in 0..<UInt64(5) { makers.append(CourseRun(course: turned(loop), error: .drifting(5), seed: seed + UInt64(10 * turn))) }
        }
        let made = try makers.map { try #require($0.trace()) }
        let traces = try runs.addCopies(of: made, count: 1000)
        let clock = ContinuousClock()
        var found = FoundPlaces()
        let all = try clock.measure { _ = try found.update(with: runs.history) { traces[$0] } }
        var places = MyPlaces()
        let show = clock.measure { places = MyPlaces(found, history: runs.history, choices: RunChoices()) }
        #expect(places.routes.map(\.attempts.count) == Array(repeating: 125, count: 8))
        #expect(places.hills.map(\.attempts.count) == Array(repeating: 125, count: 8))
        let nothing = try clock.measure { _ = try found.update(with: runs.history) { traces[$0] } }
        let findings = Findings(runs.history, places: places, records: Records([]), choices: RunChoices())
        let find = clock.measure { _ = findings.best(of: runs.history.runs) }
        // Unoptimized and next to other tests, so only a real problem is this slow.
        #expect(all < .seconds(120) && show < .seconds(5) && nothing < .seconds(2) && find < .seconds(20), "\(all), \(show), \(nothing), \(find)")
    }
}

extension CourseHistory {
    /// Adds runs with the same few traces, because recording a thousand takes long.
    fileprivate mutating func addCopies(of made: [RunTrace], count: Int) throws -> [UUID: RunTrace] {
        var traces: [UUID: RunTrace] = [:], all: [(HealthRun, RunSummary)] = []
        for number in 0..<count {
            let trace = made[number % made.count], time = (trace.points.last?.time ?? 0) + Double(number % 40)
            let run = HealthRun(
                id: UUID(), activity: .run, startedAt: Date(timeIntervalSince1970: 1_800_000_000 - Double(number) * 86_400),
                time: time, distance: trace.total, weather: nil
            )
            traces[run.id] = trace
            all.append((run, RunSummary(
                run: run, climb: nil, highest: nil, movingTime: time, efforts: [], hasRoute: true, time: time, heartRate: 150,
                hasTrace: true, hasRide: false, version: 1, ends: nil, isIndoor: false, readAt: run.startedAt
            )))
        }
        setRuns(all)
        return traces
    }
}
