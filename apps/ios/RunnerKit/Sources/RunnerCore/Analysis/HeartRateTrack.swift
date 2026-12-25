/// Heart rate over running time. A reading speaks for the 30 seconds around it,
/// and longer gaps stay empty.
struct HeartRateTrack: Sendable {
    private static let reach = 30.0
    private let curve: Curve
    private let coverage: Coverage

    /// `samples` are in running time, oldest first.
    init(_ samples: [HeartRateSample], duration: Double) {
        var curve = Curve()
        var previous: HeartRateSample?
        for sample in samples {
            if let previous, sample.time - previous.time > Self.reach * 2 {
                curve.append(previous.time + Self.reach, previous.bpm)
                curve.append(sample.time - Self.reach, sample.bpm)
            }
            curve.append(sample.time, sample.bpm)
            previous = sample
        }
        self.curve = curve
        coverage = Coverage(
            samples.map { Span(start: $0.time - Self.reach, end: $0.time + Self.reach) }, until: duration
        )
    }

    /// Nil when less than half of the time was measured.
    func stats(from start: Double, to end: Double) -> (average: Double, highest: Double)? {
        guard coverage.covers(from: start, to: end, share: 0.5) else { return nil }
        let pieces = coverage.pieces(from: start, to: end)
        let time = pieces.reduce(0) { $0 + $1.end - $1.start }
        let highest = pieces.flatMap { piece in
            [curve.value(at: piece.start), curve.value(at: piece.end)] + curve.values(from: piece.start, to: piece.end)
        }.max() ?? 0
        guard time > 0 else { return (highest, highest) }
        let area = pieces.reduce(0) { $0 + curve.mean(from: $1.start, to: $1.end) * ($1.end - $1.start) }
        return (area / time, highest)
    }
}
