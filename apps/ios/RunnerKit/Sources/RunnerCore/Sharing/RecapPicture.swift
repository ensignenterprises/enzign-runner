import Foundation

/// Everything on the shared picture of a week, month or year. It has no names,
/// places or run ids.
public struct RecapPicture: Equatable, Sendable {
    public enum Best: Equatable, Sendable {
        case record(BestEffort, isRace: Bool)
        case route(rank: Int, count: Int)
        case hill(rank: Int, count: Int)
        /// Beats a minute lower than usual at the same pace.
        case calmerHeart(lower: Double)
    }

    public let period: Period
    /// Nil when runs and hikes are in it together.
    public let activity: Activity?
    public let span: DateInterval
    /// Nil when there were runs but none has a distance.
    public let meters: Double?
    /// All of the period before.
    public let previousMeters: Double?
    public let change: Double?
    /// The distance of each day, week or month.
    public let bars: [PeriodTotals.Bar]
    /// The bar of today. Nil when the period is over.
    public let current: Date?
    public let count: Int
    /// Running seconds.
    public let time: Double
    public let climb: Double?
    public let best: Best?
    public let outline: SharedOutline?

    /// Meters more than in all of the period before, which is the number next to
    /// it. Nil while the period still runs and may catch up.
    public var trend: Double? {
        guard let meters, let previousMeters, current == nil || meters > previousMeters else { return nil }
        return meters - previousMeters
    }
}
