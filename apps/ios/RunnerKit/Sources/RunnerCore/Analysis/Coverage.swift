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

    /// Whether at least `share` of the time between two times is covered.
    func covers(from start: Double, to end: Double, share: Double) -> Bool {
        let found = pieces(from: start, to: end)
        guard end > start else { return !found.isEmpty }
        return found.reduce(0) { $0 + $1.end - $1.start } >= share * (end - start)
    }
}
