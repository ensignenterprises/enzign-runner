import Foundation

/// Who did the most in a month, a year or ever, worked out on the phone from what
/// everybody sent.
public struct Leaderboard: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case distance, climb
    }

    /// A month or a year, or everything.
    public enum Span: Hashable, Sendable {
        case month(Int, Int)
        case year(Int)
        case all

        fileprivate var start: String {
            switch self {
            case .month(let year, let month): String(format: "%04d-%02d-", year, month)
            case .year(let year): String(format: "%04d-", year)
            case .all: ""
            }
        }
    }

    public struct Place: Equatable, Identifiable, Sendable {
        public let id: UUID
        /// People with the same amount share a rank.
        public let rank: Int
        /// Meters.
        public let amount: Double
        /// From 0 to 1, of the first one's.
        public let share: Double
    }

    public let places: [Place]

    /// `members` are listed also when they did nothing. Outings of the owner must
    /// have the numbers that the others got, or everyone sees another ranking.
    public init(_ outings: [SharedOuting], of members: [UUID], _ activity: Activity, by kind: Kind, in span: Span) {
        var amounts = Dictionary(uniqueKeysWithValues: Set(members).map { ($0, 0.0) })
        var seen: Set<SharedOuting.Key> = []
        for outing in outings where outing.activity == activity && outing.day.hasPrefix(span.start) && amounts[outing.by.id] != nil && seen.insert(outing.key).inserted {
            amounts[outing.by.id, default: 0] += (kind == .distance ? outing.meters : outing.climb) ?? 0
        }
        let most = amounts.values.max() ?? 0
        let sorted = amounts.sorted { ($1.value, $0.key.uuidString) < ($0.value, $1.key.uuidString) }
        places = sorted.map { id, amount in
            Place(id: id, rank: 1 + sorted.count { $0.value > amount }, amount: amount, share: most > 0 ? amount / most : 0)
        }
    }

    public func rank(of person: UUID) -> Int? { places.first { $0.id == person }?.rank }
}
