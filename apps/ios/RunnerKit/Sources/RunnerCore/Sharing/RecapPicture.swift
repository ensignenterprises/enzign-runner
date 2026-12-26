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
    /// Make it with the phone's `PrivacyKey`, never with `RouteShape.whole`.
    public let outline: RouteShape?
}
