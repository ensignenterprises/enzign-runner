import Foundation

/// A distance to cover each week, and every change to it. Raising the goal
/// doesn't undo the weeks that met the old one.
public struct WeeklyGoal: Codable, Equatable, Sendable {
    public struct Change: Codable, Equatable, Sendable {
        public var date: Date
        public var meters: Double
    }

    /// Oldest first.
    public private(set) var changes: [Change]

    public init(meters: Double, from date: Date = .now) {
        changes = [Change(date: date, meters: meters)]
    }

    public var meters: Double { changes.last?.meters ?? 0 }

    public mutating func set(meters: Double, on date: Date = .now) {
        changes.removeAll { $0.date >= date }
        changes.append(Change(date: date, meters: meters))
    }

    /// The goal at the end of a week. Weeks before the first goal use that one.
    func meters(in week: DateInterval) -> Double {
        (changes.last { $0.date < week.end } ?? changes.first)?.meters ?? 0
    }

    /// Weeks in a row that met the goal, this one included once it does. One
    /// missed week is a rest when the three before it were met, and doesn't count.
    /// Leave duplicates out of `runs` first.
    public func streak(of runs: [HealthRun], now: Date = .now, calendar: Calendar = .current) -> Int {
        guard var week = calendar.dateInterval(of: .weekOfYear, for: now),
              let first = runs.map(\.startedAt).min() else { return 0 }
        var totals: [Date: Double] = [:]
        for run in runs {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: run.startedAt)?.start else { continue }
            totals[start, default: 0] += run.distance ?? 0
        }
        var met: [Bool] = []
        while week.end > first {
            let goal = meters(in: week)
            met.append(goal > 0 && (totals[week.start] ?? 0) >= goal)
            guard let before = calendar.date(byAdding: .weekOfYear, value: -1, to: week.start),
                  let next = calendar.dateInterval(of: .weekOfYear, for: before) else { break }
            week = next
        }
        // This week isn't over, so it can't be missed yet.
        if met.first == false { met.removeFirst() }

        var streak = 0, index = 0
        while index < met.count {
            if met[index] {
                streak += 1
            } else {
                let before = met.dropFirst(index + 1).prefix(3)
                guard before.count == 3, before.allSatisfy({ $0 }) else { break }
            }
            index += 1
        }
        return streak
    }
}
