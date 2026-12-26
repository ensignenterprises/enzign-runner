import Foundation
import Testing
@testable import RunnerCore

private let hour = 3600.0, day = 86_400.0
private let today = Date(timeIntervalSince1970: 1_800_000_000)

/// A straight run over a small hill. The whole route is hidden when a map
/// hides the ends, unless it is long.
private func recorded(_ startedAt: Date = today, meters: Double = 1500, speed: Double = 3) -> RunRecording {
    var recording = SyntheticRun(legs: [
        .init(meters: meters / 2, grade: 0.03, speed: speed), .init(meters: meters / 2, grade: -0.005, speed: speed),
    ]).recording()
    recording.startedAt = startedAt
    return recording
}

private func listed(_ recording: RunRecording, id: UUID = UUID(), recordedID: UUID? = nil) -> HealthRun {
    HealthRun(
        id: id, activity: recording.activity, startedAt: recording.startedAt, time: recording.elapsed,
        distance: recording.totalDistance, weather: nil, recordedID: recordedID
    )
}

/// Stands in for Health, and remembers what was read.
private actor FakeHealth {
    struct Broken: Error {}

    nonisolated let list: [HealthRun]
    private var recordings: [UUID: RunRecording]
    private var broken: Set<UUID> = []
    private(set) var isLocked = false
    private(set) var reads: [UUID] = []

    /// One run a day, newest first.
    init(_ count: Int) {
        self.init((0..<count).map { recorded(today - Double($0) * day) })
    }

    init(_ recordings: [RunRecording]) {
        list = recordings.map { listed($0) }
        self.recordings = Dictionary(uniqueKeysWithValues: zip(list.map(\.id), recordings))
    }

    func set(_ id: UUID, _ recording: RunRecording) { recordings[id] = recording }
    func setBroken(_ ids: Set<UUID>) { broken = ids }
    func setLocked(_ isLocked: Bool) { self.isLocked = isLocked }
    func forgetReads() { reads = [] }

    func read(_ run: HealthRun) throws -> RunRecording {
        if isLocked { throw RunIndex.Unavailable() }
        reads.append(run.id)
        guard !broken.contains(run.id), let recording = recordings[run.id] else { throw Broken() }
        return recording
    }
}

private actor Steps {
    private(set) var all: [RunHistory.Progress] = []
    func add(_ step: RunHistory.Progress) { all.append(step) }
}

/// Lets one side of a test wait for the other.
private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func wait() async {
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }
}

private final class Folder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(UUID().uuidString)")

    deinit { try? FileManager.default.removeItem(at: url) }

    /// A new one each time stands for the app starting again.
    func index(version: Int = 1, at date: Date = today + hour) -> RunIndex {
        RunIndex(folder: url, version: version) { date }
    }

    func file(_ run: HealthRun, _ type: String = "json") -> URL {
        url.appendingPathComponent(run.id.uuidString).appendingPathExtension(type)
    }

    var files: Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []) }
}

private let key = PrivacyKey(value: 7)

extension RunIndex {
    fileprivate func build(_ health: FakeHealth) async {
        await build(hidingEndsWith: key, reading: { try await health.read($0) })
    }
}

@Suite struct RunIndexTests {
    private let folder = Folder()

    @Test func keepsWhatRunsAddUpTo() async throws {
        let health = FakeHealth(3), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await index.build(health)

        let again = folder.index(), history = await again.history()
        #expect(history.all == health.list && history.runs == health.list)
        #expect(history.progress == .init(done: 3, total: 3))
        let run = RunAnalysis(recorded()), summary = try #require(history.summaries[health.list[0].id])
        #expect(summary.run == health.list[0] && summary.climb == run.total.gain && summary.hasRoute)
        #expect(summary.movingTime == run.total.movingTime && summary.highest == run.highest && run.highest != nil)
        #expect(summary.efforts == run.bestEfforts() && !summary.efforts.isEmpty)

        await health.forgetReads()
        await again.build(health)
        #expect(await health.reads.isEmpty)
        #expect(await again.history().revision == history.revision)
    }

    @Test func readsTheNewestFirstAndCounts() async {
        let health = FakeHealth(4), index = folder.index(), steps = Steps()
        let before = await index.update(with: health.list.reversed(), isComplete: true)
        // The list is there before anything was read.
        #expect(before.all == health.list && before.summaries.isEmpty)
        #expect(before.progress == .init(done: 0, total: 4) && !before.progress.isFinished)
        await index.build(hidingEndsWith: nil, reading: { try await health.read($0) }, onProgress: { await steps.add($0) })
        #expect(await health.reads == health.list.map(\.id))
        #expect(await steps.all == (1...4).map { .init(done: $0, total: 4) })
    }

    @Test func nothingToReadIsFinished() async {
        let index = folder.index()
        await index.update(with: [], isComplete: true)
        await index.build(FakeHealth(0))
        let history = await index.history()
        #expect(history.progress.isFinished && history.records(RunChoices()).distances.isEmpty)
        #expect(history.longest(.run) == nil && history.mostClimb(.run) == nil && history.oldest == nil)
        #expect(history.biggestWeek() == nil && history.climb(in: DateInterval(start: today, duration: day)) == nil)
        #expect(await index.routes(of: [], hidingEnds: false).isEmpty)
    }

    // MARK: Stopping and going on

    @Test func anInterruptedBuildGoesOnLater() async {
        let health = FakeHealth(5), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await Task {
            await index.build(hidingEndsWith: key) { run in
                let recording = try await health.read(run)
                // A cancelled query can end early, with half a run and no error.
                if run.id == health.list[2].id { withUnsafeCurrentTask { $0?.cancel() } }
                return recording
            }
        }.value
        #expect(await index.history().summaries.count == 2)

        await health.forgetReads()
        let next = folder.index()
        #expect(await next.history().progress == .init(done: 2, total: 5))
        await next.build(health)
        // Being stopped isn't a failure, so the third is still the first in line.
        #expect(await health.reads == health.list.dropFirst(2).map(\.id))
        #expect(await next.history().progress.isFinished)
    }

    @Test func aNewBuildTakesOver() async {
        let health = FakeHealth(3), index = folder.index(), started = Gate(), goOn = Gate()
        await index.update(with: health.list, isComplete: true)
        let first = Task {
            await index.build(hidingEndsWith: key) { run in
                await started.open()
                await goOn.wait()
                return try await health.read(run)
            }
        }
        await started.wait()
        // Neither the list nor what is known waits for the read.
        #expect(await index.history().summaries.isEmpty)
        #expect(await index.update(with: health.list, isComplete: true).all.count == 3)
        await index.build(health)
        #expect(await index.history().summaries.count == 3)
        await goOn.open()
        await first.value
        // Only the run it was busy with is read twice.
        #expect(await health.reads.count == 4)
        #expect(await index.history().progress.isFinished)
    }

    @Test func aRunThatCrashesTheAppGoesLast() async {
        let health = FakeHealth(3), started = Gate(), goOn = Gate()
        let crashed = folder.index()
        await crashed.update(with: health.list, isComplete: true)
        let lost = Task {
            await crashed.build(hidingEndsWith: key) { _ in
                await started.open()
                await goOn.wait()
                throw FakeHealth.Broken()
            }
        }
        await started.wait()
        // The app starts again while the first run was being read.
        await folder.index().build(health)
        #expect(await health.reads == [1, 2, 0].map { health.list[$0].id })
        lost.cancel()
        await goOn.open()
        await lost.value
    }

    // MARK: Failures

    @Test func aRunThatAlwaysFailsHoldsUpNothing() async {
        let health = FakeHealth(4), bad = health.list[0].id
        await health.setBroken([bad])
        await folder.index().update(with: health.list, isComplete: true)
        for start in 0..<5 {
            await health.forgetReads()
            let index = folder.index()
            await index.build(health)
            let history = await index.history(), reads = await health.reads
            #expect(history.summaries.count == 3 && history.progress == .init(done: 4, total: 4))
            // One try at each of three starts, then none.
            #expect(reads == (start == 0 ? health.list.map(\.id) : start < 3 ? [bad] : []))
        }
        // A week later it gets another chance, and this time it works.
        await health.setBroken([])
        let later = folder.index(at: today + 8 * day)
        await later.build(health)
        #expect(await health.reads == [bad])
        #expect(await later.history().summaries.count == 4)
        await health.forgetReads()
        await folder.index(at: today + 8 * day).build(health)
        #expect(await health.reads.isEmpty)
    }

    @Test func aStuckRunGoesLast() async {
        let health = FakeHealth(2), stuck = health.list[0].id
        let clock = Clock(), index = RunIndex(folder: folder.url, version: 1) { clock.date }
        await index.update(with: health.list, isComplete: true)
        await Task {
            await index.build(hidingEndsWith: key) { _ in
                clock.advance(by: 90)
                withUnsafeCurrentTask { $0?.cancel() }
                throw CancellationError()
            }
        }.value
        await index.build(health)
        #expect(await health.reads == [health.list[1].id, stuck])
    }

    @Test func manyFailuresInARowStopTheBuildButNotForever() async {
        let health = FakeHealth(25), index = folder.index()
        await health.setBroken(Set(health.list.prefix(12).map(\.id)))
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        #expect(await health.reads.count == 10)
        #expect(await index.history().progress.isFinished == false)
        await index.build(health)
        #expect(await index.history().summaries.count == 13)
        #expect(await index.history().progress.isFinished)
    }

    @Test func aLockedPhoneIsNobodysFault() async {
        let health = FakeHealth(3), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await health.setLocked(true)
        for _ in 0..<5 { await index.build(health) }
        #expect(await index.history().progress == .init(done: 0, total: 3))
        #expect(folder.files == ["runs.json"])
        await health.setLocked(false)
        await index.build(health)
        #expect(await health.reads == health.list.map(\.id))
        // Locked again: everything that is known stays.
        await health.setLocked(true)
        let next = folder.index()
        await next.build(health)
        #expect(await next.history().summaries.count == 3)
    }

    @Test func filesThatCantBeReadYetAreReadLater() async throws {
        let health = FakeHealth(2)
        await folder.index().update(with: health.list, isComplete: true)
        await folder.index().build(health)
        // A folder in place of the file fails like a locked file does.
        let files = ["runs.json", folder.file(health.list[0]).lastPathComponent].map(folder.url.appendingPathComponent)
        for file in files {
            try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("away"))
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        }
        let index = folder.index()
        #expect(await index.history().summaries.count == 1)
        for file in files {
            try FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: file.appendingPathExtension("away"), to: file)
        }
        await index.update(with: health.list, isComplete: true)
        #expect(await index.history().summaries.count == 2)
    }

    // MARK: Changes

    @Test func aNewVersionReadsEverythingAgain() async {
        let health = FakeHealth(3), bad = health.list[1].id
        await health.setBroken([bad])
        let old = folder.index()
        await old.update(with: health.list, isComplete: true)
        for _ in 0..<4 { await old.build(health) }
        await health.forgetReads()
        await health.setBroken([])

        let new = folder.index(version: 2), before = await new.history()
        // What was known still shows until it is replaced.
        #expect(before.summaries.count == 2 && before.progress == .init(done: 0, total: 3))
        await new.build(health)
        #expect(await health.reads == health.list.map(\.id))
        let after = await new.history()
        #expect(after.summaries.count == 3 && after.progress.isFinished && after.revision > before.revision)
        await folder.index(version: 2).build(health)
        #expect(await health.reads.count == 3)
    }

    /// Summaries from before routes and hills know less, but still show.
    @Test func aSummaryFromTheFirstVersionStillShows() async throws {
        let health = FakeHealth(2)
        await folder.index().update(with: health.list, isComplete: true)
        await folder.index().build(health)
        for run in health.list {
            let data = try Data(contentsOf: folder.file(run))
            var entry = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            var summary = try #require(entry["summary"] as? [String: Any])
            for name in ["time", "heartRate", "hasTrace", "highest", "hasRide"] { summary[name] = nil }
            entry["summary"] = summary
            try JSONSerialization.data(withJSONObject: entry).write(to: folder.file(run))
        }
        let index = folder.index(version: 2), before = await index.history()
        #expect(before.summaries.count == 2 && !before.progress.isFinished)
        #expect(before.summaries.values.allSatisfy { $0.hasTrace == nil && $0.highest == nil && !$0.efforts.isEmpty })
        await index.build(health)
        #expect(await index.history().summaries.values.allSatisfy { $0.hasTrace == true && $0.time != nil && $0.highest != nil && $0.hasRide == false })
        #expect(try index.trace(of: health.list[0].id) != nil)
    }

    @Test func aCrashWithANewVersionCountsToo() async {
        let health = FakeHealth(2)
        await folder.index().update(with: health.list, isComplete: true)
        await folder.index().build(health)
        await health.forgetReads()
        await health.setBroken([health.list[0].id])
        for _ in 0..<5 { await folder.index(version: 2).build(health) }
        #expect(await health.reads.count { $0 == health.list[0].id } == 3)
    }

    @Test func damagedFilesAreMadeAgain() async throws {
        let health = FakeHealth(4), runs = health.list
        await folder.index().update(with: runs, isComplete: true)
        await folder.index().build(health)
        await health.forgetReads()

        try Data(contentsOf: folder.file(runs[0])).prefix(100).write(to: folder.file(runs[0]))
        try Data().write(to: folder.file(runs[1]))
        try Data("{".utf8).write(to: folder.file(runs[2], "route"))
        try FileManager.default.removeItem(at: folder.file(runs[3], "route"))
        try Data("no".utf8).write(to: folder.url.appendingPathComponent("runs.json"))

        let index = folder.index()
        // Without the list, the summaries still know their runs.
        #expect(await index.history().all == Array(runs[2...]))
        await index.update(with: runs, isComplete: true)
        await index.build(health)
        #expect(await health.reads == [runs[0].id, runs[1].id])
        // A route is only missed once the map wants it.
        let revision = await index.history().revision
        #expect(await index.routes(of: runs, hidingEnds: false).map(\.id) == [runs[0].id, runs[1].id])
        await index.build(health)
        #expect(await health.reads.suffix(2) == [runs[2].id, runs[3].id])
        #expect(await index.routes(of: runs, hidingEnds: false).count == 4)
        #expect(await index.history().revision > revision)
    }

    @Test func onlyACompleteListRemovesRuns() async throws {
        let health = FakeHealth(3), runs = health.list, index = folder.index()
        await index.update(with: runs, isComplete: true)
        await index.build(health)
        let some = await index.update(with: [runs[1]], isComplete: false)
        #expect(some.all == runs && some.summaries.count == 3)
        #expect(await index.update(with: [], isComplete: false).all == runs)

        let stray = listed(recorded())
        try Data("no".utf8).write(to: folder.file(stray))
        let rest = await index.update(with: [runs[0], runs[2]], isComplete: true)
        #expect(rest.all == [runs[0], runs[2]] && rest.summaries.count == 2)
        #expect(rest.revision > some.revision)
        #expect(folder.files.count == 7)
        #expect(await folder.index().history().all == rest.all)
    }

    @Test func aRunDeletedWhileItIsReadStaysGone() async {
        let health = FakeHealth(2), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await index.build(hidingEndsWith: key) { run in
            await index.update(with: [health.list[1]], isComplete: true)
            return try await health.read(run)
        }
        #expect(await index.history().summaries.keys.map { $0 } == [health.list[1].id])
        #expect(folder.files.count == 4)
    }

    @Test func aChangedRunIsReadAgain() async {
        let health = FakeHealth(2), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        await health.forgetReads()
        func changed(by meters: Double) -> HealthRun {
            var recording = recorded(health.list[1].startedAt)
            recording.totalDistance? += meters
            return listed(recording, id: health.list[1].id)
        }
        // Adding up in another order can change the last digit.
        await index.update(with: [health.list[0], changed(by: 0.001)], isComplete: true)
        await index.build(health)
        #expect(await health.reads.isEmpty)
        await index.update(with: [health.list[0], changed(by: 20)], isComplete: true)
        await index.build(health)
        await index.build(health)
        #expect(await health.reads == [health.list[1].id])
    }

    @Test func aRouteCanComeLater() async throws {
        var recording = recorded()
        recording.route = []
        let health = FakeHealth([recording]), index = folder.index(), run = health.list[0]
        await index.update(with: [run], isComplete: true)
        await index.build(health)
        #expect(await index.history().summaries[run.id]?.hasRoute == false)
        #expect(await index.history().progress.isFinished)
        let revision = await index.history().revision
        await index.build(health)
        #expect(await index.history().revision == revision)
        await health.set(run.id, recorded())
        await index.build(health)
        await index.build(health)
        #expect(await index.history().summaries[run.id]?.hasRoute == true)
        #expect(await health.reads.count == 3)
    }

    /// Back from a trip, the watch sends its runs first and their routes later.
    @Test func aRunThatArrivesLateCanStillGetItsRoute() async {
        var bare = recorded(today - 3 * day)
        let whole = bare
        bare.route = []
        let old = (1...10).map { number in
            var recording = recorded(today - Double(60 + number) * day)
            recording.route = []
            return recording
        }
        let health = FakeHealth([bare] + old), trip = health.list[0], clock = Clock()
        let index = RunIndex(folder: folder.url, version: 1) { clock.date }
        await index.update(with: Array(health.list.dropFirst()), isComplete: true)
        await index.build(health)
        clock.advance(by: hour)
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        clock.advance(by: hour)
        await health.set(trip.id, whole)
        await index.build(health)
        #expect(await index.history().summaries[trip.id]?.hasRoute == true)
    }

    /// Without permission for routes, Health gives none and no error.
    @Test func routesComeOnceTheyAreAllowed() async {
        let whole = (0..<12).map { recorded(today - Double(60 + $0) * day) }
        let health = FakeHealth(whole.map { recording in
            var recording = recording
            recording.route = []
            return recording
        })
        await folder.index().update(with: health.list, isComplete: true)
        await folder.index().build(health)
        #expect(await folder.index().history().summaries.values.allSatisfy { !$0.hasRoute })
        await health.forgetReads()

        for (run, recording) in zip(health.list, whole) { await health.set(run.id, recording) }
        let index = folder.index(at: today + 2 * day)
        await index.build(health)
        #expect(await index.history().summaries.values.allSatisfy(\.hasRoute))
        #expect(await health.reads.count == 12)
        await index.build(health)
        #expect(await health.reads.count == 12)
    }

    @Test func aFewOldRunsWithoutARouteAreLookedAtEachTime() async {
        var treadmill = recorded(today)
        treadmill.route = []
        treadmill.isIndoor = true
        let old = (0..<12).map { number in
            var recording = recorded(today - Double(60 + number) * day)
            recording.route = []
            return recording
        }
        let health = FakeHealth([treadmill] + old), clock = Clock()
        let index = RunIndex(folder: folder.url, version: 1) { clock.date }
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        let history = await index.history()
        await health.forgetReads()
        for start in 1...3 {
            clock.advance(by: hour)
            await index.build(health)
            #expect(await health.reads.count == 5 * start)
        }
        // They take turns, and a treadmill has no route to wait for.
        #expect(await Set(health.reads) == Set(health.list.dropFirst().map(\.id)))
        #expect(await index.history().revision == history.revision)
    }

    // MARK: One run, two ids

    @Test func aRunKeepsItsSummaryWhenHealthTakesItOver() async throws {
        let recording = recorded(), id = UUID(), old = recorded(today - day)
        let own = listed(recording, id: id, recordedID: id), health = FakeHealth([old])
        await health.set(id, recording)
        let index = folder.index(), before = [own] + health.list
        await index.update(with: before, isComplete: true)
        await index.build(health)
        var choices = RunChoices()
        choices.mark([own], over: 1000, asRace: true)
        choices.reject([own], over: 400)
        let records = await index.history().records(choices)

        let saved = listed(recording, recordedID: id)
        await health.forgetReads()
        await index.update(with: [saved] + health.list, isComplete: true)
        await index.build(health)
        #expect(await health.reads.isEmpty)
        for history in [await index.history(), await folder.index().history()] {
            #expect(history.all.count == 2 && history.runs.count == 2 && history.summaries.count == 2)
            #expect(history.summaries[saved.id]?.run == saved)
            #expect(history.run(id) == saved && history.run(saved.id) == saved)
            let now = history.records(choices)
            #expect(now.distances == records.distances)
            #expect(now.best(400).map(\.run) == [health.list[0].id])
            #expect(now.best(1000).count == 2)
            #expect(choices.isRace([saved], over: 1000))
        }
        #expect(await index.routes(of: [saved], hidingEnds: false).count == 1)
        #expect(folder.files.count == 7)
    }

    @Test func aRunCanMoveToHealthWhileItIsRead() async {
        let recording = recorded(), id = UUID()
        let own = listed(recording, id: id, recordedID: id), saved = listed(recording, recordedID: id)
        let index = folder.index()
        await index.update(with: [own], isComplete: true)
        await index.build(hidingEndsWith: key) { _ in
            await index.update(with: [saved], isComplete: true)
            return recording
        }
        let history = await index.history()
        #expect(history.all == [saved] && history.summaries[saved.id]?.run == saved)
        #expect(history.progress == .init(done: 1, total: 1))
    }

    @Test func aRunInHealthReplacesTheShelfsWithoutACompleteList() async {
        let recording = recorded(), id = UUID(), saved = listed(recording, recordedID: id)
        let index = folder.index()
        await index.update(with: [listed(recording, id: id, recordedID: id)], isComplete: true)
        #expect(await index.update(with: [saved], isComplete: false).all == [saved])
    }

    @Test func aRunSavedByTwoDevicesCountsOnce() async {
        let watch = recorded(), other = recorded(today - day)
        var phone = recorded(today + 20)
        phone.totalDistance = nil
        let health = FakeHealth([phone, watch, other]), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        let history = await index.history()
        #expect(history.all.count == 3 && history.runs == Array(health.list.dropFirst()))
        #expect(history.progress == .init(done: 2, total: 2))
        #expect(await health.reads == history.runs.map(\.id))
        #expect(history.records(RunChoices()).best(1000).count == 2)
        #expect(history.climb(in: DateInterval(start: today, duration: day)) == history.summaries[health.list[1].id]?.climb)

        // Both copies lead to the one that counts, with what was decided on either.
        let copies = [health.list[1], health.list[0]]
        #expect(copies.allSatisfy { history.copies(of: $0) == copies })
        #expect(history.copies(of: health.list[2]) == [health.list[2]])
        var choices = RunChoices()
        choices.reject([health.list[0]], over: 1000)
        #expect(history.records(choices).best(1000).map(\.run) == [health.list[2].id])
        #expect(history.rejected(choices).map(\.run) == [health.list[1].id])

        // Without the better one, the other counts and is read.
        await index.update(with: [health.list[0], health.list[2]], isComplete: true)
        await index.build(health)
        #expect(await index.history().summaries[health.list[0].id] != nil)
    }

    /// Another app often saves the same run without its route, and a few
    /// seconds longer.
    @Test func theCopyWithARouteCounts() async throws {
        let watch = recorded(), other = recorded(today - day)
        var app = watch
        app.route = []
        app.elapsed += 6
        let health = FakeHealth([app, watch, other]), index = folder.index(), steps = Steps()
        await index.update(with: health.list, isComplete: true)
        await index.build(hidingEndsWith: key, reading: { try await health.read($0) }, onProgress: { await steps.add($0) })
        #expect(await health.reads == health.list.map(\.id))
        #expect(await steps.all == [0, 1, 2].map { .init(done: $0, total: 2) })
        for index in [index, folder.index()] {
            let history = await index.history()
            #expect(history.runs == Array(health.list.dropFirst()) && history.progress == .init(done: 2, total: 2))
            #expect(history.records(RunChoices()).best(1000).count == 2 && history.mostClimb(.run) != nil)
            #expect(await index.routes(of: history.runs, hidingEnds: false).count == 2)
        }
        await health.forgetReads()
        await index.build(health)
        #expect(await !health.reads.contains(health.list[1].id))
    }

    @Test func aCopyOfHalfTheRunNeverCounts() async {
        var watch = recorded()
        let half = recorded(meters: 750)
        watch.route = []
        let health = FakeHealth([watch, half]), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        #expect(await index.history().runs == [health.list[0]])
        #expect(await health.reads == [health.list[0].id])
    }

    @Test func aTreadmillRunHasNoRouteInAnyCopy() async {
        var treadmill = recorded()
        // The phone saw the gym's walls.
        let phone = recorded(today + 5)
        (treadmill.route, treadmill.isIndoor) = ([], true)
        treadmill.elapsed += 6
        let health = FakeHealth([phone, treadmill]), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        #expect(await index.history().runs == [health.list[1]])
    }

    // MARK: Routes

    /// Starts 4 km south, so it runs past where the others start.
    private var passing: RunRecording {
        var recording = recorded(today - 2 * day, meters: 8000)
        for index in recording.route.indices { recording.route[index].latitude -= 4000 / 111_195 }
        return recording
    }

    @Test(arguments: [false, true]) func hidesWhereEveryRunStarts(hasPoorGPS: Bool) async throws {
        var home = recorded(meters: 3000)
        // A place now and then is too little to be sure of the start.
        if hasPoorGPS { home.route = home.route.enumerated().filter { $0.offset % 40 == 0 }.map(\.element) }
        let recordings = [home, passing], health = FakeHealth(recordings), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        #expect(await index.routes(of: health.list, hidingEnds: false).count == 2)
        // Also when a filter leaves out the run that starts there.
        for shown in [health.list, [health.list[1]]] {
            let map = VisitMap(await index.routes(of: shown, hidingEnds: true)), lines = map.lines()
            #expect(map.ids.contains(health.list[1].id))
            let drawn = try #require(RouteTrack(lines: lines.map(\.places)))
            for end in try recordings.flatMap({ [try #require($0.route.first), try #require($0.route.last)] }) {
                #expect(try #require(drawn.nearest(latitude: end.latitude, longitude: end.longitude)).away > 200)
            }
        }
    }

    @Test func hidesTheEndsOnTheMap() async throws {
        let long = recorded(meters: 4000), short = recorded(today - day)
        let health = FakeHealth([long, short]), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        // The key can't be read at first.
        await index.build(hidingEndsWith: nil, reading: { try await health.read($0) })
        #expect(await index.routes(of: health.list, hidingEnds: false).count == 2)
        #expect(await index.routes(of: health.list, hidingEnds: true).isEmpty)
        await index.build(health)
        #expect(await health.reads.count == 4)

        let hidden = await index.routes(of: health.list, hidingEnds: true)
        #expect(hidden.map(\.id) == [health.list[0].id])
        let track = try #require(hidden.first?.track), home = long.route[0], end = try #require(long.route.last)
        for place in track.lines.joined() {
            for hiddenPlace in [home, end] {
                #expect(place.meters(toLatitude: hiddenPlace.latitude, longitude: hiddenPlace.longitude) > 200)
            }
        }
        #expect(track.lines.joined().count > 50)
    }

    @Test func routesMakeAVisitMap() async throws {
        let health = FakeHealth(4), index = folder.index()
        await index.update(with: health.list, isComplete: true)
        await index.build(health)
        let routes = await index.routes(of: health.list, hidingEnds: false), map = VisitMap(routes)
        #expect(map.lines().map(\.level) == [.often])
        let middle = try #require(routes[0].track.place(at: 750))
        #expect(map.runs(nearLatitude: middle.latitude, longitude: middle.longitude) == health.list.map(\.id))
    }

    // MARK: Speed

    @Test func aThousandRunsAreQuick() async throws {
        let recording = recorded(meters: 450, speed: 5), runs = (0..<1000).map { number in
            var copy = recording
            copy.startedAt = today - Double(number) * day
            return listed(copy)
        }
        let index = folder.index(), clock = ContinuousClock()
        await index.update(with: runs, isComplete: true)
        // Without a key, because hiding the ends says nothing about the index.
        let one = clock.measure { _ = RunSummary.make(runs[0], from: recording, key: nil, version: 1, at: today) }
        let build = await clock.measure { await index.build(hidingEndsWith: nil) { _ in recording } }
        #expect(await index.history().summaries.count == 1000)

        let again = folder.index()
        var history = RunHistory()
        let load = await clock.measure { history = await again.history() }
        let update = await clock.measure { history = await again.update(with: runs, isComplete: true) }
        let records = clock.measure { #expect(history.records(RunChoices()).best(400).count == 3) }
        var routes = 0
        let map = await clock.measure { routes = await again.routes(of: runs, hidingEnds: false).count }
        #expect(history.summaries.count == 1000 && history.progress.isFinished && routes == 1000)
        // Unoptimized and next to other tests, so only a real problem is this slow.
        #expect(build < one * 3000 + .seconds(60), "\(build), \(one)")
        #expect(load < .seconds(10) && update < .seconds(5) && records < .seconds(2) && map < .seconds(20))
    }
}

/// A clock that tests can move.
private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = today + hour

    var date: Date { lock.withLock { current } }
    func advance(by seconds: Double) { lock.withLock { current += seconds } }
}

@Suite struct LightRouteTests {
    @Test func keepsAPlaceEvery20Meters() throws {
        var recording = SyntheticRun(
            legs: [.init(meters: 2000, grade: 0, speed: 3), .init(meters: 2000, grade: 0, speed: 3)],
            pauseAfterLeg: [0: 300], turn: 0.5
        ).recording()
        // A tunnel.
        recording.route.removeAll { $0.time > 200 && $0.time < 260 }
        let run = RunAnalysis(recording), whole = try #require(RouteTrack(recording, run))
        let light = try #require(LightRoute(whole).track)
        #expect(whole.lines.count == 3 && light.lines.count == 3)
        for (line, full) in zip(light.lines, whole.lines) {
            #expect(line.count < full.count / 5)
            for (a, b) in zip(line, line.dropFirst()) {
                #expect(a.meters(toLatitude: b.latitude, longitude: b.longitude) <= 20.1)
            }
            for place in line {
                let near = try #require(whole.place(at: place.distance))
                #expect(near.meters(toLatitude: place.latitude, longitude: place.longitude) < 0.2)
                #expect(abs(near.time - place.time) < 0.1)
            }
            #expect(abs(try #require(line.last).distance - (try #require(full.last)).distance) < 0.1)
        }
    }

    @Test func strangeNumbersDontCrash() throws {
        var recording = recorded()
        recording.route[100].latitude = .nan
        recording.route[200].longitude = .infinity
        recording.totalDistance = .infinity
        let made = RunSummary.make(listed(recording), from: recording, key: key, version: 1, at: today)
        let file = SavedFile<RunSummary>(
            url: FileManager.default.temporaryDirectory.appendingPathComponent("strange-\(UUID().uuidString)")
        )
        defer { try? FileManager.default.removeItem(at: file.url) }
        try file.write(made.summary)
        guard case .value(let read) = try file.read() else { Issue.record("It wasn't saved"); return }
        #expect(read.run.distance == .infinity)
    }
}
