import Foundation

public enum Period: CaseIterable, Sendable {
    case week, month, year, all
}

/// What a week, a month, a year or everything adds up to.
public struct PeriodTotals: Equatable, Sendable {
    public struct Bar: Equatable, Identifiable, Sendable {
        /// When the day, week, month or year begins.
        public var id: Date
        /// Nil when there were runs but none has a distance.
        public var meters: Double?
    }

    /// The whole period, also the part still to come.
    public let span: DateInterval
    /// Nil when there were runs but none has a distance.
    public let meters: Double?
    /// Running seconds.
    public let time: Double
    public let count: Int
    public let bars: [Bar]
    /// The distance by the same moment of the period before. Nil for `all`.
    public let previousMeters: Double?

    /// How much further than by the same moment of the period before, in
    /// meters. Nil when there is nothing to compare with.
    public var change: Double? {
        guard let meters, let previousMeters, previousMeters > 0 else { return nil }
        return meters - previousMeters
    }

    /// The bar that a moment is in. Nil when the period is over by then.
    public func current(at now: Date) -> Date? {
        guard now < span.end else { return nil }
        return bars.last { $0.id <= now }?.id
    }

    /// The current period. Leave duplicates out of `runs` first.
    public init(_ period: Period, of runs: [HealthRun], now: Date = .now, calendar: Calendar = .current) {
        let whole = Self.span(period, of: runs, now: now, calendar: calendar)
        span = whole
        let inside = runs.filter { whole.start <= $0.startedAt && $0.startedAt < whole.end }
        meters = Self.distance(of: inside)
        time = inside.reduce(0) { $0 + $1.time }
        count = inside.count
        bars = Self.pieces(of: whole, for: period, calendar: calendar).map { piece in
            Bar(id: piece.start, meters: Self.distance(of: inside.filter {
                piece.start <= $0.startedAt && $0.startedAt < piece.end
            }))
        }
        previousMeters = period.component.flatMap { component in
            guard let start = calendar.date(byAdding: component, value: -1, to: whole.start),
                  var end = calendar.date(byAdding: component, value: -1, to: now) else { return nil }
            // February has no 30th, so its last day counts in full.
            if component != .weekOfYear, calendar.component(.day, from: end) < calendar.component(.day, from: now) {
                end = calendar.dateInterval(of: .day, for: end)?.end ?? end
            }
            return Self.distance(of: runs.filter { start <= $0.startedAt && $0.startedAt < end })
        }
    }

    static func distance(of runs: [HealthRun]) -> Double? {
        let known = runs.compactMap(\.distance)
        // Runs without a distance don't make the total zero.
        return known.isEmpty && !runs.isEmpty ? nil : known.reduce(0, +)
    }

    private static func span(_ period: Period, of runs: [HealthRun], now: Date, calendar: Calendar) -> DateInterval {
        guard let component = period.component else {
            let years = [now, runs.map(\.startedAt).min() ?? now].compactMap { calendar.dateInterval(of: .year, for: $0) }
            return DateInterval(start: years.map(\.start).min() ?? now, end: years.map(\.end).max() ?? now)
        }
        return calendar.dateInterval(of: component, for: now) ?? DateInterval(start: now, duration: 0)
    }

    private static func pieces(of whole: DateInterval, for period: Period, calendar: Calendar) -> [DateInterval] {
        var pieces: [DateInterval] = [], start = whole.start
        while start < whole.end, let piece = calendar.dateInterval(of: period.bar, for: start), piece.end > start {
            // A month's first and last weeks reach outside it.
            let end = min(piece.end, whole.end)
            pieces.append(DateInterval(start: start, end: end))
            start = end
        }
        return pieces
    }
}

extension Period {
    var component: Calendar.Component? {
        switch self {
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        case .all: nil
        }
    }

    fileprivate var bar: Calendar.Component {
        switch self {
        case .week: .day
        case .month: .weekOfYear
        case .year: .month
        case .all: .year
        }
    }
}

extension [HealthRun] {
    /// Without runs that two devices or apps both saved. Of two that overlap
    /// for most of the shorter one, it keeps the one with a distance, then the
    /// longer one.
    public func withoutDuplicates() -> [HealthRun] { withCopies().map { $0[0] } }

    /// The same runs, each with its duplicates after it.
    func withCopies() -> [[HealthRun]] {
        func isBetter(_ a: HealthRun, _ b: HealthRun) -> Bool {
            (a.distance == nil) != (b.distance == nil) ? a.distance != nil : a.time > b.time
        }
        var kept: [[HealthRun]] = []
        for run in sorted(by: { $0.startedAt < $1.startedAt }) {
            let same = kept.lastIndex { others in
                let other = others[0]
                let shared = Swift.min(run.end, other.end).timeIntervalSince(Swift.max(run.startedAt, other.startedAt))
                return shared > 0.5 * Swift.min(run.time, other.time)
            }
            if let same {
                kept[same].insert(run, at: isBetter(run, kept[same][0]) ? 0 : kept[same].count)
            } else {
                kept.append([run])
            }
        }
        let copies = Dictionary(kept.map { ($0[0].id, $0) }) { first, _ in first }
        return compactMap { copies[$0.id] }
    }

    /// The meters of each week with runs. The calendar is slow to ask, so it is
    /// asked only when a run isn't in the same week as the one before.
    func weeks(calendar: Calendar) -> [DateInterval: Double] {
        var weeks: [DateInterval: Double] = [:], week: DateInterval?
        for run in self {
            if week.map({ $0.start <= run.startedAt && run.startedAt < $0.end }) != true {
                week = calendar.dateInterval(of: .weekOfYear, for: run.startedAt)
            }
            if let week { weeks[week, default: 0] += run.distance ?? 0 }
        }
        return weeks
    }
}

extension HealthRun {
    fileprivate var end: Date { startedAt.addingTimeInterval(time) }
}
