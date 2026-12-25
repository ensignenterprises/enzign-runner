/// The parts of a recording that a sensor covered, in running time.
struct Coverage: Sendable {
    private(set) var spans: [Span] = []

    /// Joins spans that are at most `gap` seconds apart.
    init(_ covered: [Span], joining gap: Double = 0, until end: Double) {
        for span in covered.sorted(by: { $0.start < $1.start }) {
            let start = max(0, span.start), stop = min(end, span.end)
            guard stop >= start else { continue }
            if let last = spans.last, start - last.end <= gap {
                spans[spans.count - 1].end = max(last.end, stop)
            } else {
                spans.append(Span(start: start, end: stop))
            }
        }
    }

    /// The covered pieces between two times.
    func pieces(from start: Double, to end: Double) -> [Span] {
        spans.compactMap {
            let from = max(start, $0.start), to = min(end, $0.end)
            return to >= from ? Span(start: from, end: to) : nil
        }
    }

    /// Whether at least `share` of the time between two times is covered, not
    /// counting the time in `ignored`.
    func covers(from start: Double, to end: Double, share: Double, ignoring ignored: [Span] = []) -> Bool {
        let found = pieces(from: start, to: end)
        guard end > start else { return !found.isEmpty }
        let needed = end - start - Self.overlap(ignored, from: start, to: end)
        let covered = found.reduce(0) {
            $0 + $1.end - $1.start - Self.overlap(ignored, from: $1.start, to: $1.end)
        }
        return covered >= share * needed
    }

    /// The uncovered parts longer than `length` seconds, up to `end`.
    func gaps(longerThan length: Double, until end: Double) -> [Span] {
        var gaps: [Span] = [], reached = 0.0
        for span in spans + [Span(start: end, end: end)] {
            if span.start - reached > length { gaps.append(Span(start: reached, end: span.start)) }
            reached = max(reached, span.end)
        }
        return gaps
    }

    static func overlap(_ spans: [Span], from start: Double, to end: Double) -> Double {
        spans.reduce(0) { $0 + max(0, min(end, $1.end) - max(start, $1.start)) }
    }
}
