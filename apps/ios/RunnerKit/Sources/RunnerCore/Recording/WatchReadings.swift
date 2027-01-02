import Foundation

public struct WatchReadings: Sendable {
    public private(set) var beats: [HeartRateSample] = []
    public private(set) var energy: [Measured] = []
    private var previous: (time: Double, amount: Double)?

    public init() {}

    mutating func receive(_ update: WatchUpdate, since start: Date) {
        let time = update.date.timeIntervalSince(start)
        guard time >= 0 else { return }
        if let bpm = update.bpm, bpm.isFinite, bpm > 0, let date = update.pulseDate {
            let at = date.timeIntervalSince(start)
            if at >= 0, at <= time, at > (beats.last?.time ?? -1) {
                beats.append(HeartRateSample(time: at, bpm: bpm))
            }
        }
        guard let amount = update.calories, amount.isFinite, amount >= 0 else { return }
        if let previous {
            guard time > previous.time, amount >= previous.amount else { return }
            if amount > previous.amount {
                energy.append(Measured(start: previous.time, end: time, amount: amount - previous.amount))
            }
        }
        previous = (time, amount)
    }

    mutating func breakInterval() { previous = nil }
}

extension RunRecording {
    /// Keep workout-linked samples intact. Background readings can span
    /// unrelated activity, so only accept whole intervals inside active time.
    public mutating func fillMissingWatchData(pulse: [Measured], calories: [Measured]) {
        let clock = ActiveClock(elapsed: elapsed, pauses: pauses)
        func usable(_ sample: Measured) -> Bool {
            let span = sample.span
            return sample.amount.isFinite && sample.amount > 0 && span.start >= 0 &&
                span.end >= span.start && span.end <= elapsed &&
                !clock.hasPause(from: span.start, to: span.end)
        }
        if heartRate.isEmpty {
            var beats: [HeartRateSample] = []
            for item in pulse.filter(usable).sorted(by: { $0.span.start < $1.span.start }) {
                let at = (item.span.start + item.span.end) / 2
                if at > (beats.last?.time ?? -1) { beats.append(HeartRateSample(time: at, bpm: item.amount)) }
            }
            heartRate = beats
        }
        if energy.isEmpty {
            for item in calories.filter(usable).sorted(by: { $0.span.start < $1.span.start })
                where item.span.end > item.span.start && item.span.start >= (energy.last?.span.end ?? 0) {
                energy.append(item)
            }
        }
    }
}
