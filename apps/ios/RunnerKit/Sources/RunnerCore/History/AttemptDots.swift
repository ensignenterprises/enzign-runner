import Foundation

/// A dot for every attempt on a route or hill over time, ready to draw.
public struct AttemptDots: Equatable, Sendable {
    public enum Value: Sendable {
        /// The fastest is at the top.
        case time
        /// The highest is at the top.
        case heartRate
    }

    public struct Dot: Equatable, Identifiable, Sendable {
        /// The run.
        public let id: UUID
        /// From 0 at the first attempt to 1 at the last.
        public let x: Double
        /// From 0 at the top to 1 at the bottom.
        public let y: Double
    }

    public let value: Value
    /// Oldest first. Leaves out attempts without a heart rate when that is shown.
    public let dots: [Dot]
    /// The values at the top and at the bottom: seconds, or beats a minute.
    public let top: Double
    public let bottom: Double
    public let from: Date
    public let to: Date
    /// Where the usual time is, from 0 at the top. Nil for the heart rate.
    public let usual: Double?

    /// Nil with fewer than two dots, which show nothing over time.
    public init?(_ attempts: Attempts, by value: Value) {
        let known = attempts.all.compactMap { attempt in
            (value == .time ? attempt.time : attempt.heartRate).map { (attempt: attempt, value: $0) }
        }
        guard known.count > 1, let first = known.first?.attempt.startedAt, let last = known.last?.attempt.startedAt,
              let low = known.map(\.value).min(), let high = known.map(\.value).max() else { return nil }
        let (top, bottom) = value == .time ? (low, high) : (high, low), length = last.timeIntervalSince(first)
        func height(_ value: Double) -> Double { high > low ? (value - top) / (bottom - top) : 0.5 }
        dots = known.map { attempt, value in
            Dot(id: attempt.run, x: length > 0 ? attempt.startedAt.timeIntervalSince(first) / length : 0.5, y: height(value))
        }
        self.value = value
        (self.top, self.bottom, from, to) = (top, bottom, first, last)
        usual = value == .time ? height(attempts.usual) : nil
    }
}
