import Foundation
import Testing
@testable import RunnerCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
    calendar.firstWeekday = 1
    return calendar
}()

private func date(_ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 8)) ?? .distantPast
}

@Suite struct RunHistoryTests {
    /// Runs with a distance and a climb, newest first.
    private func history(_ parts: [(Activity, Date, meters: Double?, climb: Double?)], hasRide: Bool? = false) -> RunHistory {
        var history = RunHistory()
        for (activity, startedAt, meters, climb) in parts {
            let run = HealthRun(id: UUID(), activity: activity, startedAt: startedAt, time: 1800, distance: meters, weather: nil)
            history.all.append(run)
            history.summaries[run.id] = RunSummary(
                run: run, climb: climb, highest: climb.map { $0 + 200 }, movingTime: 1800 - (climb ?? 0),
                efforts: [BestEffort(distance: 400, time: 100 + (meters ?? 0) / 1000, start: 0)],
                hasRoute: false, time: 1800, heartRate: nil, hasTrace: false, hasRide: hasRide, version: 1,
                ends: nil, isIndoor: false, readAt: startedAt
            )
        }
        history.runs = history.all
        return history
    }

    @Test func findsTheBiggest() throws {
        let history = history([
            (.run, date(12, 23), 5000, 40), (.hike, date(12, 21), 15_000, 900), (.run, date(12, 12), 12_000, nil),
            (.run, date(12, 11), 8000, 120), (.run, date(3, 1), nil, nil),
        ])
        #expect(history.longest(.run)?.meters == 12_000 && history.longest(.hike)?.meters == 15_000)
        #expect(history.mostClimb(.run)?.meters == 120 && history.mostClimb(.hike)?.meters == 900)
        #expect(history.highest(.run)?.meters == 320 && history.highest(.hike)?.meters == 1100)
        // The first of two equal ones holds it.
        #expect(history.longestTime(.run)?.run.startedAt == date(3, 1) && history.longestTime(.hike)?.seconds == 900)
        let week = try #require(history.biggestWeek(calendar: calendar))
        // Both weeks have 20 km, and the first one holds it.
        #expect(week.meters == 20_000 && week.week.contains(date(12, 11)))
        #expect(history.oldest?.startedAt == date(3, 1))
        #expect(history.run(UUID()) == nil)
    }

    @Test func runsAndHikesAddUpApart() {
        let history = history([
            (.run, date(12, 23), 5000, 40), (.hike, date(12, 21), 15_000, 900), (.run, date(12, 12), 12_000, nil),
        ])
        let runs = history.only(.run), hikes = history.only(.hike), december = DateInterval(start: date(12, 1), end: date(12, 31))
        #expect(runs.runs.count == 2 && hikes.runs.count == 1 && runs.runs + hikes.runs == runs.all + hikes.all)
        #expect(runs.climb(in: december) == 40 && hikes.climb(in: december) == 900 && history.climb(in: december) == 940)
        #expect(runs.biggestWeek(calendar: calendar)?.meters == 12_000 && hikes.biggestWeek(calendar: calendar)?.meters == 15_000)
        #expect(runs.oldest?.startedAt == date(12, 12) && runs.revision == history.revision && runs.progress == history.progress)
    }

    @Test func climbsInAPeriod() {
        let history = history([(.run, date(12, 23), 5000, 40), (.run, date(12, 22), 5000, nil), (.run, date(11, 3), 5000, 70)])
        func climb(_ period: Period, now: Date = date(12, 24)) -> Double? {
            history.climb(in: PeriodTotals(period, of: history.runs, now: now, calendar: calendar).span)
        }
        #expect(climb(.week) == 40 && climb(.year) == 110 && climb(.all) == 110)
        #expect(climb(.month, now: date(6, 1)) == nil)
    }

    @Test func theMapShowsWhatWasChosen() {
        let runs = history([
            (.run, date(12, 23), 5000, nil), (.hike, date(12, 21), 9000, nil), (.run, date(-1, 3), 5000, nil),
        ]).runs
        func shown(_ edit: (inout VisitFilter) -> Void) -> [HealthRun] {
            var filter = VisitFilter()
            edit(&filter)
            return filter.runs(in: runs, calendar: calendar)
        }
        #expect(shown { _ in } == runs)
        #expect(shown { $0.showsHikes = false } == [runs[0], runs[2]])
        #expect(shown { $0.showsRuns = false } == [runs[1]])
        #expect(shown { $0.year = 2025 } == [runs[2]])
        #expect(shown { ($0.year, $0.showsRuns) = (2025, false) }.isEmpty)
        #expect(VisitFilter.years(of: runs, calendar: calendar) == [2026, 2025])
        #expect(VisitFilter.years(of: [], calendar: calendar).isEmpty)
    }

    @Test func progressDoubles() {
        #expect([0, 1, 2, 3, 4, 7, 8, 1000].map { RunHistory.Progress(done: $0, total: 1000).doublings } == [0, 1, 2, 2, 3, 3, 4, 10])
    }

    @Test func nothingIsBiggestWithoutRuns() {
        let history = history([(.run, date(12, 23), nil, nil)])
        #expect(history.longest(.run) == nil && history.mostClimb(.run) == nil && history.highest(.run) == nil)
        #expect(history.longest(.hike) == nil && history.longestTime(.hike) == nil)
    }

    @Test func aDriveHomeIsNotTheBiggest() {
        for activity in Activity.allCases {
            let history = history([(activity, date(12, 23), 36_000, 700)], hasRide: true)
            #expect(history.longest(activity) == nil && history.longestTime(activity) == nil)
            #expect(history.mostClimb(activity) == nil && history.highest(activity) == nil)
        }
    }

    @Test func unknownRestsAreNoMovingTime() {
        let history = history([(.run, date(12, 23), 5000, 40), (.hike, date(12, 21), 9000, 400)], hasRide: nil)
        #expect(history.longestTime(.run) != nil && history.longestTime(.hike) == nil)
        #expect(history.longest(.hike)?.meters == 9000)
    }

    @Test func aPlaceBelowTheSeaCanBeTheHighest() {
        #expect(history([(.hike, date(12, 23), 5000, -286)]).highest(.hike)?.meters == -86)
    }

    @Test func runsAndHikesHaveTheirOwnRecords() {
        let history = history([(.run, date(12, 23), 9000, 40), (.hike, date(12, 1), 5000, 40)])
        var choices = RunChoices()
        #expect(history.records(choices).best(400).map(\.run) == [history.runs[0].id])
        #expect(history.records(choices, of: .hike).best(400).map(\.run) == [history.runs[1].id])
        choices.reject([history.runs[1]], over: 400)
        #expect(history.records(choices, of: .hike).distances.isEmpty && history.rejected(choices, of: .hike).count == 1)
        #expect(history.records(choices).distances == [400] && history.rejected(choices).isEmpty)
    }

    @Test func rejectedRecordsComeBack() throws {
        let history = history([(.run, date(12, 23), 5000, 40), (.run, date(12, 1), 9000, 40)])
        var choices = RunChoices()
        for run in history.runs { choices.reject([run], over: 400) }
        #expect(history.records(choices).distances.isEmpty)
        let rejected = history.rejected(choices)
        #expect(rejected.map(\.run) == history.runs.map(\.id) && rejected.allSatisfy { $0.effort.distance == 400 })
        choices.restore([history.runs[1]], over: 400)
        #expect(history.records(choices).best(400).map(\.run) == [history.runs[1].id])
        #expect(history.rejected(choices).count == 1)
    }
}

@Suite struct RunChoicesTests {
    private let file = RunChoicesFile(url: FileManager.default.temporaryDirectory
        .appendingPathComponent("choices-\(UUID().uuidString)").appendingPathComponent("choices.json"))

    private func run(_ id: UUID = UUID(), recordedID: UUID? = nil) -> HealthRun {
        HealthRun(id: id, activity: .run, startedAt: date(12, 1), time: 1800, distance: 5000, weather: nil, recordedID: recordedID)
    }

    private func removeFiles() { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }

    @Test func savesAndLoads() throws {
        defer { removeFiles() }
        #expect(try file.load() == RunChoices())
        var choices = RunChoices()
        #expect(choices.goal == nil)
        choices.setGoal(meters: 20_000, on: date(11, 1))
        choices.setGoal(meters: 30_000, on: date(12, 1))
        choices.mark([run()], over: 5000, asRace: true)
        choices.reject([run()], over: 1609.344)
        try file.save(choices)
        #expect(try file.load() == choices)
        #expect(choices.goal?.meters == 30_000 && choices.goal?.changes.count == 2)
    }

    @Test func followARunToItsNewID() {
        let id = UUID(), own = run(id, recordedID: id), saved = run(recordedID: id), other = run()
        var choices = RunChoices()
        choices.mark([own], over: 5000, asRace: true)
        choices.reject([own], over: 5000)
        #expect(choices.isRace([saved], over: 5000) && choices.isRejected([saved], over: 5000))
        #expect(!choices.isRace([other], over: 5000) && !choices.isRejected([saved], over: 1000))
        choices.mark([saved], over: 5000, asRace: false)
        choices.restore([saved], over: 5000)
        #expect(choices == RunChoices())
    }

    /// Only the whole course was measured, not the fastest 5 km on the way.
    @Test func aRaceIsOnlyItsOwnDistance() {
        let half = run()
        var choices = RunChoices()
        choices.mark([half], over: 21_097.5, asRace: true)
        #expect(choices.isRace([half], over: 21_097.5) && !choices.isRace([half], over: 5000))
    }

    @Test func aChoiceCountsForEveryCopy() {
        let phone = run(), watch = run(), other = run()
        var choices = RunChoices()
        choices.mark([phone], over: 5000, asRace: true)
        choices.reject([phone], over: 1000)
        #expect(choices.isRace([watch, phone], over: 5000) && choices.isRejected([watch, phone], over: 1000))
        #expect(!choices.isRace([watch, other], over: 5000))
        choices.mark([watch, phone], over: 5000, asRace: false)
        choices.restore([watch, phone], over: 1000)
        #expect(choices == RunChoices())
        // Also once the copy it was made on is gone.
        choices.mark([watch, phone], over: 5000, asRace: true)
        #expect(choices.isRace([phone], over: 5000) && choices.isRace([watch], over: 5000))
    }

    @Test func aDamagedFileIsPutAside() throws {
        defer { removeFiles() }
        try file.save(RunChoices())
        for text in ["", "{\"goal\":", "[]"] {
            try Data(text.utf8).write(to: file.url)
            #expect(try file.load() == RunChoices())
            #expect(try Data(contentsOf: file.url.appendingPathExtension("damaged")) == Data(text.utf8))
            #expect(!FileManager.default.fileExists(atPath: file.url.path))
        }
    }

    @Test func aDamagedPartCostsOnlyItself() throws {
        defer { removeFiles() }
        var choices = RunChoices()
        choices.setGoal(meters: 20_000)
        try file.save(choices)
        let text = try String(contentsOf: file.url, encoding: .utf8).replacingOccurrences(of: "\"races\":[]", with: "\"races\":7")
        #expect(text.contains("7"))
        try Data(text.utf8).write(to: file.url)
        #expect(try file.load().goal?.meters == 20_000)
    }

    @Test func aFileThatCantBeReadIsNotEmpty() throws {
        defer { removeFiles() }
        try FileManager.default.createDirectory(at: file.url, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try file.load() }
    }
}

extension RecordingShelfTests {
    @Test func aFileThatCantBeReadIsNotGone() throws {
        let shelf = RecordingShelf(folder: FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: shelf.folder) }
        #expect(try shelf.everyFinished().isEmpty)
        for isFinished in [true, false] {
            let journal = try shelf.journal(UUID())
            journal.add(.started(.run, at: date(12, 1)))
            if isFinished { journal.add(.finished(time: 60)) }
            try journal.sync()
        }
        #expect(try shelf.everyFinished().count == 1)
        try FileManager.default.createDirectory(
            at: shelf.folder.appendingPathComponent("\(UUID().uuidString).jsonl"), withIntermediateDirectories: false
        )
        #expect(throws: (any Error).self) { try shelf.everyFinished() }
    }
}
