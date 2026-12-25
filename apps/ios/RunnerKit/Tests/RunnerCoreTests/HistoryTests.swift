import Foundation
import Testing
@testable import RunnerCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
    calendar.firstWeekday = 1
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 8) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)) ?? .distantPast
}

private func run(_ startedAt: Date, _ meters: Double?, time: Double = 1800) -> HealthRun {
    HealthRun(id: UUID(), activity: .run, startedAt: startedAt, time: time, distance: meters, weather: nil)
}

@Suite struct PeriodTotalsTests {
    /// A Friday.
    private let now = date(2026, 12, 25, 12)

    private func totals(_ period: Period, _ runs: [HealthRun]) -> PeriodTotals {
        PeriodTotals(period, of: runs, now: now, calendar: calendar)
    }

    @Test func addsUpTheWeek() {
        let week = totals(.week, [
            run(date(2026, 12, 19), 9000), run(date(2026, 12, 20), 5000),
            run(date(2026, 12, 25), 3000), run(date(2026, 12, 25, 10), 1000),
        ])
        #expect(week.meters == 9000 && week.count == 3 && week.time == 5400)
        #expect(week.bars.map(\.meters) == [5000, 0, 0, 0, 0, 4000, 0])
        // Saturday the 19th comes after this point of last week.
        #expect(week.previousMeters == 0)
    }

    @Test func comparesWithTheSamePointBefore() {
        let runs = [run(date(2026, 12, 18, 11), 4000), run(date(2026, 12, 18, 13), 7000)]
        #expect(totals(.week, runs).previousMeters == 4000)
        // A run in November counts up to the 25th at noon.
        #expect(totals(.month, [run(date(2026, 11, 25, 11), 4000), run(date(2026, 11, 26), 7000)]).previousMeters == 4000)
        #expect(totals(.year, [run(date(2025, 12, 1), 4000), run(date(2025, 12, 28), 7000)]).previousMeters == 4000)
        #expect(totals(.all, runs).previousMeters == nil)
    }

    @Test func aChangeNeedsSomethingToCompareWith() {
        let before = run(date(2026, 12, 18, 11), 4000), now = run(date(2026, 12, 24), 3000)
        #expect(totals(.week, [now, before]).change == -1000 && totals(.week, [before]).change == -4000)
        #expect(totals(.week, [now]).change == nil && totals(.all, [now, before]).change == nil)
    }

    @Test func aShortMonthBeforeStopsAtItsEnd() {
        let march = PeriodTotals(
            .month, of: [run(date(2026, 2, 28), 4000), run(date(2026, 3, 1), 7000)],
            now: date(2026, 3, 31, 12), calendar: calendar
        )
        #expect(march.previousMeters == 4000 && march.meters == 7000)
    }

    @Test func leapYearsCompareTheSameDate() {
        func before(_ runs: [HealthRun], now: Date) -> Double? {
            PeriodTotals(.year, of: runs, now: now, calendar: calendar).previousMeters
        }
        #expect(before([run(date(2028, 3, 1), 1000), run(date(2028, 3, 2), 500)], now: date(2029, 3, 1, 12)) == 1000)
        #expect(before([run(date(2027, 3, 1), 1000), run(date(2027, 3, 2), 500)], now: date(2028, 3, 1, 12)) == 1000)
        #expect(before([run(date(2027, 2, 28, 20), 1000), run(date(2027, 3, 1), 500)], now: date(2028, 2, 29, 12)) == 1000)
    }

    @Test func clockChangesKeepTheTimeOfDay() {
        func before(_ startedAt: Date, now: Date) -> Double? {
            PeriodTotals(.week, of: [run(startedAt, 1000)], now: now, calendar: calendar).previousMeters
        }
        // Clocks go forward on Sunday, March 8.
        #expect(before(date(2026, 3, 1, 8) + 1800, now: date(2026, 3, 8, 9)) == 1000)
        #expect(before(date(2026, 3, 8, 9) + 1800, now: date(2026, 3, 15, 9)) == 0)
    }

    @Test func eachPeriodHasItsOwnBars() {
        let runs = [run(date(2024, 5, 1), 1000), run(date(2026, 12, 1), 2000), run(date(2026, 12, 6), 3000)]
        // December 2026 starts on a Tuesday and touches five weeks.
        #expect(totals(.month, runs).bars.map(\.meters) == [2000, 3000, 0, 0, 0])
        #expect(totals(.year, runs).bars.count == 12)
        #expect(totals(.year, runs).bars.last?.meters == 5000)
        #expect(totals(.all, runs).bars.map(\.meters) == [1000, 0, 5000])
        #expect(totals(.all, []).bars.count == 1)
    }

    @Test func anUnknownDistanceIsNotZero() {
        let week = totals(.week, [run(date(2026, 12, 21), nil)])
        #expect(week.meters == nil && week.count == 1)
        #expect(week.bars.map(\.meters) == [0, nil, 0, 0, 0, 0, 0])
        #expect(totals(.week, []).meters == 0)
    }

    @Test func aRunSavedTwiceCountsOnce() {
        let watch = run(date(2026, 12, 25), 5000), phone = run(date(2026, 12, 25) + 20, nil, time: 1850)
        let next = run(date(2026, 12, 25) + 1700, 2000, time: 600)
        #expect([phone, watch, next].withoutDuplicates().map(\.id) == [watch.id, next.id])
    }
}

@Suite struct WeeklyGoalTests {
    private let now = date(2026, 12, 25, 12)

    /// Meters for this week, then each week before it.
    private func streak(_ weeks: [Double], goal: WeeklyGoal = WeeklyGoal(meters: 20_000, from: date(2026, 1, 1))) -> Int {
        let runs = weeks.enumerated().filter { $0.element > 0 }.map { index, meters in
            run(calendar.date(byAdding: .weekOfYear, value: -index, to: date(2026, 12, 23)) ?? now, meters)
        }
        return goal.streak(of: runs, now: now, calendar: calendar)
    }

    @Test func countsWeeksInARow() {
        #expect(streak([21_000, 20_000, 25_000, 3000, 30_000]) == 3)
        #expect(streak([]) == 0)
        #expect(streak([5000]) == 0)
    }

    @Test func thisWeekIsNotMissedYet() {
        #expect(streak([5000, 20_000, 25_000]) == 2)
    }

    @Test func oneRestWeekInFourIsFine() {
        #expect(streak([20_000, 20_000, 0, 20_000, 20_000, 20_000]) == 5)
        #expect(streak([5000, 0, 20_000, 20_000, 20_000]) == 3)
        #expect(streak([20_000, 0, 0, 20_000, 20_000, 20_000]) == 1)
        #expect(streak([20_000, 0, 20_000, 20_000, 0, 20_000, 20_000, 20_000]) == 1)
    }

    @Test func aHigherGoalKeepsOldWeeks() {
        var goal = WeeklyGoal(meters: 10_000, from: date(2026, 12, 1))
        goal.set(meters: 30_000, on: date(2026, 12, 21))
        #expect(goal.meters == 30_000)
        #expect(streak([31_000, 12_000, 11_000, 10_000], goal: goal) == 4)
        #expect(streak([20_000, 12_000, 11_000], goal: goal) == 2)
    }

    @Test func theOrderOfTheRunsDoesNotMatter() {
        let runs = [date(2026, 12, 21), date(2026, 12, 13), date(2026, 12, 23), date(2026, 12, 19, 23)].map { run($0, 10_000) }
        #expect(WeeklyGoal(meters: 20_000, from: now).streak(of: runs, now: now, calendar: calendar) == 2)
    }

    @Test func savesAndLoads() throws {
        let goal = WeeklyGoal(meters: 10_000, from: now)
        #expect(try JSONDecoder().decode(WeeklyGoal.self, from: JSONEncoder().encode(goal)) == goal)
    }
}
