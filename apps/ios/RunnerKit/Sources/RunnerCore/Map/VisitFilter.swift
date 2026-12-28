import Foundation

/// What the map of every run shows.
public struct VisitFilter: Equatable, Sendable {
    public var showsRuns = true
    public var showsHikes = true
    /// Nil for every year.
    public var year: Int?
    /// Leaves out the area around each start and finish.
    public var hidesEnds = false

    public init(showsRuns: Bool = true, showsHikes: Bool = true) {
        (self.showsRuns, self.showsHikes) = (showsRuns, showsHikes)
    }

    /// The runs to draw, in the order given.
    public func runs(in runs: [HealthRun], calendar: Calendar = .current) -> [HealthRun] {
        runs.filter { run in
            (run.activity == .hike ? showsHikes : showsRuns)
                && (year.map { calendar.component(.year, from: run.startedAt) == $0 } ?? true)
        }
    }

    /// The years to choose from, newest first.
    public static func years(of runs: [HealthRun], calendar: Calendar = .current) -> [Int] {
        Set(runs.map { calendar.component(.year, from: $0.startedAt) }).sorted(by: >)
    }
}
