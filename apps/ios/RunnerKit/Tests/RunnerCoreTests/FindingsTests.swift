import Foundation
import Testing
@testable import RunnerCore

private let day = 86_400.0
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func attempt(_ number: Int, _ time: Double, bpm: Double? = 150) -> Attempt {
    let run = HealthRun(id: UUID(), activity: .run, startedAt: start + Double(number) * day, time: time, distance: 5000, weather: nil)
    return Attempt(run, time: time, heartRate: bpm, start: 0, end: 5000)
}

/// Oldest first.
private func attempts(_ times: [Double], bpm: [Double?] = []) throws -> Attempts {
    try #require(Attempts(times.enumerated().map { attempt($0.offset, $0.element, bpm: $0.offset < bpm.count ? bpm[$0.offset] : 150) }))
}

@Suite struct AttemptsTests {
    private func ranks(_ times: [Double]) throws -> [Int] {
        let all = try attempts(times)
        return all.all.map(all.rank)
    }

    @Test func fiveSecondsOrLessIsATie() throws {
        #expect(try ranks([1000, 1005, 1006, 1011]) == [1, 1, 2, 3])
        #expect(try ranks([1000]) == [1])
        // Compared as they are shown.
        #expect(try ranks([1000.4, 1005.4]) == [1, 1] && ranks([1000.4, 1005.6]) == [1, 2])
    }

    @Test func bestUsualAndLatest() throws {
        let odd = try attempts([1100, 1000, 1040]), even = try attempts([1100, 1000, 1040, 1061])
        #expect(odd.best.time == 1000 && odd.usual == 1040 && odd.latest.time == 1040)
        #expect(even.usual == 1051 && even.latest.time == 1061)
        #expect(Attempts([]) == nil)
        // The first to run a time holds it.
        #expect(try attempts([1000, 1000]).best.startedAt == start)
    }

    @Test func racesTheBestTheLastAndTheFirst() throws {
        let all = try attempts([1100, 1090, 1000, 1080, 1070, 1050, 900])
        #expect(all.rivals(of: all.all[5].run).map(\.time) == [1000, 1070, 1100, 1080])
        // Only earlier ones, and nobody twice.
        #expect(all.rivals(of: all.all[2].run).map(\.time) == [1090, 1100])
        #expect(all.rivals(of: all.all[0].run).isEmpty && all.rivals(of: UUID()).isEmpty)
        #expect(all.bestRace.run.time == 900 && all.bestRace.rivals.map(\.time) == [1000, 1050, 1070, 1080])
        #expect(try attempts([1000]).bestRace.rivals.isEmpty)
    }

    @Test func standsOutOnlyWithAPast() throws {
        func newestStandsOut(_ times: [Double]) throws -> Bool {
            let all = try attempts(times)
            return all.standsOut(all.latest)
        }
        #expect(try !newestStandsOut([1100, 1100, 1000]))
        #expect(try newestStandsOut([1100, 1100, 1100, 1000]))
        #expect(try !newestStandsOut([1100, 1100, 1100, 1096]))
        #expect(try !newestStandsOut([1100, 1100, 1000, 1050]))
        #expect(try newestStandsOut([1100, 1100, 1100, 1000, 1050]))
        // Third of twelve is good, and fourth isn't.
        #expect(try newestStandsOut(Array(repeating: 1100, count: 9) + [1000, 1010, 1020]))
        #expect(try !newestStandsOut(Array(repeating: 1100, count: 19) + [1000, 1010, 1020, 1030]))
    }

    @Test func noticesACalmerHeart() throws {
        func lower(_ times: [Double], _ bpm: [Double?]) throws -> Double? {
            let all = try attempts(times, bpm: bpm)
            return all.calmerHeart(in: all.latest)
        }
        #expect(try lower([1000, 1010, 990, 1000], [156, 154, 155, 150]) == 5)
        #expect(try lower([1000, 1010, 990, 1000], [156, 154, 155, 152]) == nil)
        // Slower ones say nothing, nor do those without a heart rate.
        #expect(try lower([1000, 1100, 990, 1000], [156, 154, 155, 140]) == nil)
        #expect(try lower([1000, 1010, 990, 1000], [156, nil, 155, 140]) == nil)
        #expect(try lower([1000, 1010, 990, 1000], [156, 154, 155, nil]) == nil)
    }
}

@Suite struct AttemptDotsTests {
    @Test func theFastestIsAtTheTop() throws {
        let all = try attempts([1100, 1000, 1050]), dots = try #require(AttemptDots(all, by: .time))
        #expect(dots.dots.map(\.y) == [1, 0, 0.5] && dots.dots.map(\.x) == [0, 0.5, 1])
        #expect(dots.dots.map(\.id) == all.all.map(\.run))
        #expect(dots.top == 1000 && dots.bottom == 1100 && dots.usual == 0.5)
        #expect(dots.from == start && dots.to == start + 2 * day)
    }

    @Test func theHighestHeartRateIsAtTheTop() throws {
        let dots = try #require(AttemptDots(try attempts([1100, 1000, 1050], bpm: [150, nil, 160]), by: .heartRate))
        #expect(dots.dots.map(\.y) == [1, 0] && dots.top == 160 && dots.bottom == 150 && dots.usual == nil)
    }

    @Test func needsTwoToShowAnything() throws {
        #expect(AttemptDots(try attempts([1000]), by: .time) == nil)
        #expect(AttemptDots(try attempts([1000, 1100], bpm: [nil, 150]), by: .heartRate) == nil)
        // The same time twice is a level line.
        #expect(try #require(AttemptDots(try attempts([1000, 1000]), by: .time)).dots.map(\.y) == [0.5, 0.5])
    }
}

@Suite struct FindingsTests {
    private static let loop = SyntheticCourse.loop

    private func history(_ speeds: [Double], bpm: [Double] = []) throws -> CourseHistory {
        try CourseHistory(speeds.enumerated().map { index, speed in
            CourseRun(course: Self.loop, speed: speed, bpm: index < bpm.count ? bpm[index] : 150, seed: UInt64(index))
        })
    }

    @Test func nothingStandsOutAtFirst() throws {
        for count in 0...3 {
            var runs = try history(Array(repeating: 3, count: count))
            let findings = try runs.findings()
            #expect(runs.history.runs.allSatisfy { findings.of($0).isEmpty })
            #expect(findings.best(of: runs.history.runs) == nil)
        }
        // A treadmill run in between is fine too.
        var runs = try history([3])
        runs.setRuns([(runs.history.runs[0], try #require(runs.history.summaries.values.first))])
        #expect(try runs.findings().of(runs.history.runs[0]).isEmpty)
    }

    @Test func theBestRunHasThree() throws {
        var runs = try history([2.9, 2.9, 2.9, 2.9, 3.1], bpm: [155, 155, 155, 155, 150])
        let findings = try runs.findings(), newest = runs.history.runs[0], found = findings.of(newest)
        #expect(found.count == Findings.most)
        guard case .record(let record, let isRace) = found[0] else { Issue.record("\(found)"); return }
        #expect(record.run == newest.id && record.effort.distance == 1609.344 && !isRace)
        let route = try #require(findings.places.route(of: newest.id)), hill = try #require(findings.places.hills(of: newest.id).first)
        #expect(found[1] == .route(route.id, rank: 1, count: 5) && found[2] == .hill(hill.id, rank: 1, count: 5))
        #expect(findings.best(of: runs.history.runs)?.run == newest)
        // Everyone else is one of the rest.
        #expect(runs.history.runs.dropFirst().allSatisfy { findings.of($0).isEmpty })

        // A rejected record makes room for the next.
        for distance in BestEffort.distances { runs.choices.reject([newest], over: distance) }
        #expect(try runs.findings().of(newest).first == .route(route.id, rank: 1, count: 5))
        // Taken out of the route, only the hill is left.
        runs.choices.take([newest], outOfRoute: true)
        #expect(try runs.findings().of(newest) == [.hill(hill.id, rank: 1, count: 5)])
    }

    @Test func aCalmHeartAtTheSamePace() throws {
        var runs = try history([3, 3, 3, 3], bpm: [156, 157, 155, 149])
        let findings = try runs.findings(), newest = runs.history.runs[0]
        let route = try #require(findings.places.route(of: newest.id))
        #expect(findings.of(newest).contains(.calmerHeart(route.id, lower: 7)))
    }
}

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    calendar.firstWeekday = 1
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 8)) ?? .distantPast
}

@Suite struct RecapTests {
    /// Newest first. Only the list, without any route.
    private func findings(_ runs: [(Date, meters: Double?)]) -> Findings {
        var history = RunHistory()
        history.all = runs.map { HealthRun(id: UUID(), activity: .run, startedAt: $0.0, time: 1800, distance: $0.meters, weather: nil) }
        history.runs = history.all
        return Findings(history, places: MyPlaces(), records: history.records(RunChoices()), choices: RunChoices())
    }

    @Test func comparesWithThePeriodBefore() {
        let findings = findings([
            (date(2026, 12, 20), 9000), (date(2026, 3, 5), 6000), (date(2025, 12, 28), 4000), (date(2025, 6, 1), 5000), (date(2023, 5, 1), 1000),
        ])
        let year = Recap(.year, around: date(2026, 12, 25), findings: findings, now: date(2026, 12, 25), calendar: calendar)
        #expect(year.totals.meters == 15_000 && year.totals.count == 2 && year.totals.time == 3600 && year.totals.bars.count == 12)
        // All of last year is shown, but the year isn't over yet.
        #expect(year.previousMeters == 9000 && year.change == 10_000)
        #expect(year.climb == nil && year.best == nil && year.outlineRuns.isEmpty)
        #expect(year.earlier == date(2025, 12, 28) && year.later == nil)
        // The bar of this month is lit, and in a year that is over none is.
        #expect(year.picture(outline: nil).current == calendar.date(from: DateComponents(year: 2026, month: 12)))

        let last = Recap(.year, around: date(2025, 2, 1), findings: findings, now: date(2026, 12, 25), calendar: calendar)
        #expect(last.totals.meters == 9000 && last.previousMeters == nil && last.change == nil)
        #expect(last.picture(outline: nil).current == nil)
        #expect(last.earlier == date(2023, 5, 1) && last.later == date(2026, 3, 5))
        let first = Recap(.year, around: date(2023, 2, 1), findings: findings, now: date(2026, 12, 25), calendar: calendar)
        #expect(first.earlier == nil && first.later == date(2025, 6, 1))
    }

    /// The arrow is next to all of the period before, so it must be about that.
    @Test func theTrendWaitsForTheEndOfThePeriod() {
        let before = [(date(2026, 12, 18), Optional(12_000.0)), (date(2026, 12, 14), 6000)]
        func trend(_ meters: Double, today: Date) -> Double? {
            let findings = findings([(date(2026, 12, 21), meters: meters)] + before.map { ($0.0, meters: $0.1) })
            let week = Recap(.week, around: date(2026, 12, 21), findings: findings, now: today, calendar: calendar)
            #expect(week.previousMeters == 18_000)
            return week.picture(outline: nil).trend
        }
        // On Tuesday it is ahead of last Tuesday, but not of the whole week.
        #expect(trend(9000, today: date(2026, 12, 22)) == nil && trend(20_000, today: date(2026, 12, 22)) == 2000)
        #expect(trend(9000, today: date(2026, 12, 28)) == -9000)
    }

    @Test func aFullMonthBeforeCountsInFull() {
        let findings = findings([(date(2026, 2, 28), 5000), (date(2026, 1, 31), 8000)])
        let month = Recap(.month, around: date(2026, 2, 3), findings: findings, now: date(2026, 5, 1), calendar: calendar)
        #expect(month.previousMeters == 8000 && month.change == -3000)
        // An empty month after it is there to look at, up to today.
        #expect(month.later == date(2026, 5, 1))
    }

    /// A hike can be slower than any run and still be the best hike.
    @Test func aHikeHoldsTheRecordOfHikes() throws {
        var history = RunHistory()
        for (activity, day, seconds) in [(Activity.hike, 20, 5000.0), (.run, 18, 1500), (.hike, 3, 6000), (.run, 1, 1600)] {
            let run = HealthRun(id: UUID(), activity: activity, startedAt: date(2026, 12, day), time: seconds, distance: 5000, weather: nil)
            history.all.append(run)
            history.summaries[run.id] = RunSummary(
                run: run, climb: nil, highest: nil, movingTime: seconds, efforts: [BestEffort(distance: 5000, time: seconds, start: 0)],
                hasRoute: false, time: seconds, heartRate: nil, hasTrace: false, hasRide: false, version: 1, ends: nil, isIndoor: false,
                readAt: run.startedAt
            )
        }
        history.runs = history.all
        let choices = RunChoices()
        let findings = Findings(
            history, places: MyPlaces(), records: history.records(choices), hikeRecords: history.records(choices, of: .hike), choices: choices
        )
        for (activity, seconds) in [(Activity.hike, 5000.0), (.run, 1500)] {
            let recap = Recap(.month, of: activity, around: date(2026, 12, 25), findings: findings, now: date(2026, 12, 25), calendar: calendar)
            guard case .record(let record, _) = try #require(recap.best).finding else {
                Issue.record("No record")
                continue
            }
            #expect(record.effort.time == seconds)
        }
    }

    @Test func looksBackOnRunsOrHikes() {
        var history = RunHistory()
        history.all = [(Activity.hike, 20, 15_000.0), (.run, 18, 9000), (.hike, 3, 7000)].map { activity, day, meters in
            HealthRun(id: UUID(), activity: activity, startedAt: date(2026, 12, day), time: 1800, distance: meters, weather: nil)
        }
        history.runs = history.all
        let findings = Findings(history, places: MyPlaces(), records: history.records(RunChoices()), choices: RunChoices())
        func recap(_ activity: Activity?) -> Recap {
            Recap(.month, of: activity, around: date(2026, 12, 25), findings: findings, now: date(2026, 12, 25), calendar: calendar)
        }
        #expect(recap(.run).totals.meters == 9000 && recap(.hike).totals.meters == 22_000 && recap(nil).totals.meters == 31_000)
        #expect(recap(.hike).picture(outline: nil).count == 2 && recap(.hike).picture(outline: nil).activity == .hike)
        #expect(recap(nil).picture(outline: nil).activity == nil)
    }

    @Test func worksWithoutRuns() {
        for period in Period.allCases {
            let recap = Recap(period, around: date(2026, 12, 25), findings: findings([]), now: date(2026, 12, 25), calendar: calendar)
            #expect(recap.totals.count == 0 && recap.previousMeters == nil && recap.earlier == nil && recap.later == nil)
            #expect(recap.picture(outline: nil).best == nil)
        }
        let unknown = Recap(.week, around: date(2026, 12, 25), findings: findings([(date(2026, 12, 24), nil)]), now: date(2026, 12, 25), calendar: calendar)
        #expect(unknown.totals.meters == nil && unknown.picture(outline: nil).bars.compactMap(\.meters).allSatisfy { $0 == 0 })
    }
}

/// Nothing in the picture may tell where someone runs, or lives.
@Suite struct RecapPrivacyTests {
    /// Five runs of the same loop and its hill, so all kinds of findings have a
    /// name and a place to give away.
    private func runs(name: String, east: Double = 0) throws -> CourseHistory {
        let loop = SyntheticCourse.loop
        let course = SyntheticCourse(corners: loop.corners.map { ($0.east + east, $0.north) }, hills: loop.hills)
        var runs = try CourseHistory((0..<5).map { CourseRun(course: course, speed: 2.8 + 0.1 * Double($0), seed: UInt64($0)) })
        let places = try runs.places()
        runs.choices.name(places.routes[0], name)
        runs.choices.name(places.hills[0], name)
        return runs
    }

    /// Its best finding is a record, a rank on the route or a rank on the hill.
    private func recap(_ runs: CourseHistory, without rejected: Int) throws -> Recap {
        var runs = runs
        let newest = runs.history.runs[0]
        for run in runs.history.runs {
            if rejected > 0 { for distance in BestEffort.distances { runs.choices.reject([run], over: distance) } }
            if rejected > 1 { runs.choices.take([run], outOfRoute: true) }
        }
        return Recap(.year, around: newest.startedAt, findings: try runs.findings(), now: newest.startedAt, calendar: calendar)
    }

    private func outline(_ recap: Recap, _ runs: CourseHistory) throws -> (recording: RunRecording, shape: SharedOutline) {
        let recording = try #require(recap.outlineRuns.first.flatMap { runs.recordings[$0.id] })
        return (recording, try #require(SharedOutline(recording, key: PrivacyKey(value: 7))))
    }

    @Test(arguments: 0...2) func thePictureTellsNoPlaces(rejected: Int) throws {
        let runs = try runs(name: "Secret loop"), recap = try recap(runs, without: rejected)
        #expect(recap.best?.run == runs.history.runs[0] && recap.outlineRuns.first == runs.history.runs[0] && recap.climb != nil)
        let (recording, shape) = try outline(recap, runs), picture = recap.picture(outline: shape)
        switch picture.best {
        case .record: #expect(rejected == 0)
        case .route(let rank, let count): #expect(rejected == 1 && rank == 1 && count == 5)
        case .hill(let rank, let count): #expect(rejected == 2 && rank == 1 && count == 5)
        case .calmerHeart, nil: Issue.record("\(picture)")
        }

        var numbers: [Double] = []
        func check(_ value: Any) {
            #expect(!(value is String) && !(value is UUID) && !(value is RouteTrack.Place) && !(value is RoutePoint))
            if let number = value as? Double { numbers.append(number) }
            for child in Mirror(reflecting: value).children { check(child.value) }
        }
        check(picture)
        #expect(numbers.count > 100)
        let latitudes = recording.route.map(\.latitude), longitudes = recording.route.map(\.longitude)
        for (low, high) in [(latitudes.min(), latitudes.max()), (longitudes.min(), longitudes.max())] {
            let area = (try #require(low))...(try #require(high))
            #expect(!numbers.contains { area.contains($0) })
        }
    }

    /// Whatever the picture shows can't depend on where the runs were.
    @Test(arguments: 0...2) func theSameRunsInAnotherTownGiveTheSamePicture(rejected: Int) throws {
        let here = try recap(runs(name: "Home"), without: rejected).picture(outline: nil)
        let there = try recap(runs(name: "Away", east: 300_000), without: rejected).picture(outline: nil)
        #expect(here.best != nil && here == there)
    }

    @Test func theOutlineHidesTheEndsLikeOtherPictures() throws {
        let runs = try runs(name: "Home"), recap = try recap(runs, without: 0), (recording, shape) = try outline(recap, runs)
        #expect(recap.picture(outline: shape).outline == shape && shape.shape != RouteShape.whole(recording))
        let home = try #require(recording.route.first)
        let drawn = RouteShape.visible(recording, key: PrivacyKey(value: 7)).joined()
        #expect(try #require(drawn.map { $0.distance(to: home) }.min()) >= 200)
        // Nothing is drawn unless someone asks for it with a key.
        #expect(recap.picture(outline: nil).outline == nil)
    }

    /// Of a short loop nothing is left, so the next longest gets its turn.
    @Test func triesOtherRunsForTheOutline() throws {
        let short = SyntheticCourse(corners: [(0, 0), (0, 300), (300, 300), (300, 0), (0, 0)])
        var runs = try CourseHistory([CourseRun(course: .road), CourseRun(course: .loop), CourseRun(course: short), CourseRun(course: .road)])
        let findings = try runs.findings(), newest = runs.history.runs[0].startedAt
        let recap = Recap(.year, around: newest, findings: findings, now: newest, calendar: calendar)
        #expect(recap.outlineRuns.map(\.distance).map { ($0 ?? 0).rounded() } == [SyntheticCourse.loop, .road, .road].map { $0.length.rounded() })
        #expect(SharedOutline(try #require(runs.recordings[runs.history.runs[1].id]), key: PrivacyKey(value: 7)) == nil)
    }

    /// Half a climb would look like all of it.
    @Test func waitsUntilEveryRunWasRead() throws {
        var history = try runs(name: "Home").history
        history.progress = RunHistory.Progress(done: 4, total: 5)
        let findings = Findings(history, places: MyPlaces(), records: history.records(RunChoices()), choices: RunChoices())
        let newest = history.runs[0].startedAt
        let picture = Recap(.year, around: newest, findings: findings, now: newest, calendar: calendar).picture(outline: nil)
        #expect(picture.count == 5 && picture.meters != nil && picture.climb == nil && picture.best == nil)
    }
}
