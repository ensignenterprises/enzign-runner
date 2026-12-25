/// Turns time since the start into running time, which stops during pauses.
struct ActiveClock: Sendable {
    let pauses: [Span]
    let duration: Double

    init(elapsed: Double, pauses: [Span]) {
        var merged: [Span] = []
        for pause in pauses.sorted(by: { $0.start < $1.start }) {
            let start = min(max(pause.start, 0), elapsed)
            let end = min(max(pause.end, 0), elapsed)
            guard end > start else { continue }
            if let last = merged.last, start <= last.end {
                merged[merged.count - 1].end = max(last.end, end)
            } else {
                merged.append(Span(start: start, end: end))
            }
        }
        self.pauses = merged
        duration = elapsed - merged.reduce(0) { $0 + $1.end - $1.start }
    }

    func active(_ time: Double) -> Double {
        var paused = 0.0
        for pause in pauses where pause.start < time {
            paused += min(time, pause.end) - pause.start
        }
        return min(max(time - paused, 0), duration)
    }

    func isPaused(at time: Double) -> Bool {
        pauses.contains { $0.start < time && time < $0.end }
    }

    /// Whether a pause falls anywhere between two times.
    func hasPause(from start: Double, to end: Double) -> Bool {
        pauses.contains { $0.start < end && $0.end > start }
    }

    func active(_ amounts: [Measured]) -> [Measured] {
        amounts.map { Measured(start: active($0.span.start), end: active($0.span.end), amount: $0.amount) }
    }
}
