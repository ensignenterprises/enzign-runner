import Foundation

/// One week, month or year to look back on.
public struct Recap: Sendable {
    public let period: Period
    /// Nil when runs and hikes are in it together.
    public let activity: Activity?
    public let totals: PeriodTotals
    /// The whole period before, not only up to the same day. Nil when there was
    /// nothing then.
    public let previousMeters: Double?
    /// Meters more than by the same point of the period before, or than all of
    /// it once this one is over. Nil when there is nothing to compare with.
    public let change: Double?
    /// Meters. Nil when no run has a known climb, and until every run was read,
    /// because a part of it would look like all of it.
    public let climb: Double?
    /// Nil when nothing stands out, and until every run was read.
    public let best: (run: HealthRun, finding: Finding)?
    /// The runs whose outline can go in the picture: the best one, then the
    /// longest with a route. Of a short one, nothing may be left once its ends
    /// are hidden, so take the first that works. Only a few, because each is
    /// read from Health.
    public let outlineRuns: [HealthRun]
    /// A day in the closest period before or after this one with runs, to move
    /// there. Nil when there is none.
    public let earlier: Date?
    public let later: Date?
    private let current: Date?

    /// The week, month or year with a date in it, of only the runs or only the
    /// hikes, or of both.
    public init(
        _ period: Period, of activity: Activity? = nil, around date: Date, findings all: Findings, now: Date = .now,
        calendar: Calendar = .current
    ) {
        let findings = activity.map(all.only) ?? all
        self.activity = activity
        let history = findings.history, runs = history.runs
        self.period = period
        let totals = PeriodTotals(period, of: runs, now: date, calendar: calendar), span = totals.span
        self.totals = totals
        func inside(_ span: DateInterval) -> [HealthRun] {
            runs.filter { span.start <= $0.startedAt && $0.startedAt < span.end }
        }
        let previousSpan = period.component.flatMap { calendar.dateInterval(of: $0, for: span.start.addingTimeInterval(-1)) }
        let before = previousSpan.map(inside) ?? []
        let previousMeters = PeriodTotals.distance(of: before).flatMap { $0 > 0 ? $0 : nil }
        self.previousMeters = previousMeters
        if now < span.end {
            change = PeriodTotals(period, of: runs, now: now, calendar: calendar).change
        } else {
            change = totals.meters.flatMap { meters in previousMeters.map { meters - $0 } }
        }
        current = totals.current(at: now)
        let own = inside(span), isRead = history.progress.isFinished
        climb = isRead ? history.climb(in: span) : nil
        best = isRead ? findings.best(of: own) : nil
        func hasRoute(_ run: HealthRun) -> Bool { history.summaries[run.id]?.hasRoute == true }
        let longest = own.filter(hasRoute).sorted { $0.distance ?? 0 > $1.distance ?? 0 }
        let first = best.flatMap { hasRoute($0.run) ? $0.run : nil }
        outlineRuns = Array(([first].compactMap { $0 } + longest.filter { $0.id != first?.id }).prefix(3))
        earlier = period == .all ? nil : runs.first { $0.startedAt < span.start }?.startedAt
        later = period == .all ? nil : runs.last { $0.startedAt >= span.end }?.startedAt ?? (now >= span.end ? now : nil)
    }

    /// What the shared picture shows: only numbers, and at most one outline with
    /// its ends hidden.
    public func picture(outline: SharedOutline?) -> RecapPicture {
        RecapPicture(
            period: period, activity: activity, span: totals.span, meters: totals.meters, previousMeters: previousMeters, change: change,
            bars: totals.bars, current: current, count: totals.count, time: totals.time, climb: climb,
            best: best.map { RecapPicture.Best($0.finding) }, outline: outline
        )
    }
}

extension RecapPicture.Best {
    /// Leaves out which run, route or hill it was.
    public init(_ finding: Finding) {
        switch finding {
        case .record(let record, let isRace): self = .record(record.effort, isRace: isRace)
        case .route(_, let rank, let count): self = .route(rank: rank, count: count)
        case .hill(_, let rank, let count): self = .hill(rank: rank, count: count)
        case .calmerHeart(_, let lower): self = .calmerHeart(lower: lower)
        }
    }
}
