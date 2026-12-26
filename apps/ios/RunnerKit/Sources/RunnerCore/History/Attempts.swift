import Foundation

/// One run on a route or up a hill.
public struct Attempt: Identifiable, Hashable, Sendable {
    public let run: UUID
    public let startedAt: Date
    /// Running seconds, rounded like on the run's own page, so two times that
    /// look the same are the same.
    public let time: Double
    public let heartRate: Double?
    /// Celsius.
    public let temperature: Double?
    /// The part of the run it was, in meters from the start of the run. A route
    /// is the whole run.
    public let start: Double
    public let end: Double

    public var id: UUID { run }

    init(_ run: HealthRun, time: Double, heartRate: Double?, start: Double, end: Double) {
        self.run = run.id
        startedAt = run.startedAt
        self.time = time.rounded()
        self.heartRate = heartRate
        temperature = run.weather?.temperature
        self.start = start
        self.end = end
    }
}

/// Every attempt on one route or hill. There is always at least one.
public struct Attempts: Equatable, Sendable {
    /// GPS can't tell times apart that are this many seconds apart or less.
    public static let tie = 5.0

    /// Oldest first.
    public let all: [Attempt]
    public let fastestFirst: [Attempt]

    init?(_ attempts: [Attempt]) {
        guard !attempts.isEmpty else { return nil }
        all = attempts.sorted { $0.startedAt < $1.startedAt }
        // The first to run a time holds it.
        fastestFirst = attempts.sorted { ($0.time, $0.startedAt) < ($1.time, $1.startedAt) }
    }

    public var count: Int { all.count }
    public var best: Attempt { fastestFirst[0] }
    public var latest: Attempt { all[all.count - 1] }

    /// The time in the middle, in seconds.
    public var usual: Double {
        let middle = count / 2
        return count % 2 == 1 ? fastestFirst[middle].time : ((fastestFirst[middle - 1].time + fastestFirst[middle].time) / 2).rounded()
    }

    /// One more than the attempts that were clearly faster. In a tie, both have
    /// the better rank.
    public func rank(of attempt: Attempt) -> Int { 1 + fastestFirst.count { $0.time < attempt.time - Self.tie } }

    public func attempt(of run: UUID) -> Attempt? { all.first { $0.run == run } }

    /// Up to four earlier attempts to race a run against: the best, the one
    /// before it, the first, and the next best.
    public func rivals(of run: UUID) -> [Attempt] {
        guard let own = attempt(of: run) else { return [] }
        let earlier = all.filter { $0.startedAt < own.startedAt }
        let fastest = fastestFirst.filter { $0.startedAt < own.startedAt }
        let wanted = [fastest.first, earlier.last, earlier.first].compactMap { $0 } + fastest
        return Array(wanted.reduce(into: [Attempt]()) { if !$0.contains($1) { $0.append($1) } }.prefix(Self.mostRivals))
    }

    /// The best attempt, and up to four others to race it against.
    public var bestRace: (run: Attempt, rivals: [Attempt]) {
        (best, Array(fastestFirst.dropFirst().prefix(Self.mostRivals)))
    }

    private static let mostRivals = 4

    /// Whether an attempt is among the best three and clearly faster than
    /// three in four of the others. The first few can't stand out.
    func standsOut(_ attempt: Attempt) -> Bool {
        let slower = all.count { $0.time > attempt.time + Self.tie }
        return hasPast(before: attempt) && rank(of: attempt) <= 3 && 4 * slower >= 3 * (count - 1)
    }

    /// How many beats a minute lower the heart was than in earlier attempts at
    /// the same pace. Nil unless it is clearly lower.
    func calmerHeart(in attempt: Attempt) -> Double? {
        guard let own = attempt.heartRate else { return nil }
        let before = all.filter { $0.startedAt < attempt.startedAt && abs($0.time - attempt.time) <= 0.03 * attempt.time }
            .compactMap(\.heartRate).sorted()
        guard before.count >= Self.fewest else { return nil }
        let middle = before.count / 2
        let usual = before.count % 2 == 1 ? before[middle] : (before[middle - 1] + before[middle]) / 2
        let lower = (usual - own).rounded()
        return lower >= 4 ? lower : nil
    }

    private static let fewest = 3

    private func hasPast(before attempt: Attempt) -> Bool {
        all.count { $0.startedAt < attempt.startedAt } >= Self.fewest
    }
}
