import Foundation

/// All days shared in this group, independent of the leaderboard period.
public struct MemberHistory {
    public let outings: [SharedOuting]
    public let days: Int
    public let seconds: Double
    public let distance: Double?
    public let longest: Double?
    public let climb: Double?
    public let biggestClimb: Double?

    public init(_ group: GroupState, member: UUID, activity: Activity, mine: [SharedOuting]) {
        var seen = Set<SharedOuting.Key>()
        let rows = group.outings(by: member, mine: mine)
            .filter { $0.activity == activity && seen.insert($0.key).inserted }
            .sorted { $0.day > $1.day }
        outings = rows
        days = Set(rows.map(\.day)).count
        seconds = rows.reduce(0) { $0 + $1.seconds }
        // Never present a partial sum as a total.
        let lengths = rows.compactMap(\.meters), gains = rows.compactMap(\.climb)
        distance = !rows.isEmpty && lengths.count == rows.count ? lengths.reduce(0, +) : nil
        longest = lengths.max()
        climb = !rows.isEmpty && gains.count == rows.count ? gains.reduce(0, +) : nil
        biggestClimb = gains.max()
    }
}

extension GroupState {
    public func outings(by person: UUID, mine: [SharedOuting]) -> [SharedOuting] {
        guard isIn, member(person) != nil else { return [] }
        guard person == me else { return outings.filter { $0.by.id == person } }
        // Recipients can have different permissions. Only numbers are common to everyone who got it.
        return shared(mine).filter { $0.by.id == person }.map { $0.showing(ShareChoice()) }
    }
}
