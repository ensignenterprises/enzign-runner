import Foundation

/// The owner's best efforts over all their runs, fastest first.
public struct Records: Equatable, Sendable {
    /// One run's efforts.
    public struct Entry: Equatable, Sendable {
        public var run: UUID
        public var startedAt: Date
        public var efforts: [BestEffort]

        public init(run: UUID, startedAt: Date, efforts: [BestEffort]) {
            self.run = run
            self.startedAt = startedAt
            self.efforts = efforts
        }
    }

    public struct Record: Hashable, Sendable {
        public var run: UUID
        public var startedAt: Date
        public var effort: BestEffort
    }

    /// One run's effort over one distance.
    public struct Key: Codable, Hashable, Sendable {
        public var run: UUID
        public var distance: Double

        public init(run: UUID, distance: Double) {
            self.run = run
            self.distance = distance
        }
    }

    /// In order of distance. A distance never covered is left out.
    public let distances: [Double]
    private let records: [Double: [Record]]

    /// Leave duplicates out first, or one run takes two places.
    public init(_ entries: [Entry], rejected: Set<Key> = []) {
        let all = entries.flatMap { entry in
            entry.efforts
                .filter { !rejected.contains(Key(run: entry.run, distance: $0.distance)) }
                .map { Record(run: entry.run, startedAt: entry.startedAt, effort: $0) }
        }
        // The first to run a time holds it.
        records = Dictionary(grouping: all, by: \.effort.distance).mapValues { records in
            records.sorted { ($0.effort.time, $0.startedAt) < ($1.effort.time, $1.startedAt) }
        }
        distances = records.keys.sorted()
    }

    public func best(_ distance: Double, count: Int = 3) -> [Record] {
        Array((records[distance] ?? []).prefix(count))
    }

    /// Fastest first.
    func all(_ distance: Double) -> [Record] { records[distance] ?? [] }

    /// 1 when a run holds the record. Nil when it has no effort there.
    public func rank(of run: UUID, over distance: Double) -> Int? {
        records[distance]?.firstIndex { $0.run == run }.map { $0 + 1 }
    }

    /// The distances a run holds the record for, shortest first.
    public func held(by run: UUID) -> [Double] { distances.filter { rank(of: run, over: $0) == 1 } }
}
