import Foundation

public struct WatchReadings: Sendable {
    public private(set) var beats: [HeartRateSample] = []
    public private(set) var energy: [Measured] = []
    private var intervalStart = 0.0
    private var total = 0.0
    private var stream: Date?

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
        if let launch = update.launchedAt, stream != launch {
            stream = launch
            total = 0
            intervalStart = max(intervalStart, launch.timeIntervalSince(start))
        }
        guard time >= intervalStart, amount >= total else { return }
        if amount > total, time > intervalStart {
            energy.append(Measured(start: intervalStart, end: time, amount: amount - total))
            total = amount
            intervalStart = time
        }
    }

    // HealthKit's cumulative total survives a pause. Only the time interval
    // starts over, so the next increment belongs entirely to resumed time.
    mutating func resume(at time: Double) { intervalStart = time }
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

extension RunRecording {
    /// Prefer the source covering more active time, independently for each
    /// metric. Never add two sources' totals or replace workout-linked data.
    public mutating func recoverWatchData(live: [HeartRateSample], energy liveEnergy: [Measured],
                                          pulse: [Measured], calories: [Measured]) {
        let missingPulse = heartRate.isEmpty, missingEnergy = energy.isEmpty
        fillMissingWatchData(pulse: pulse, calories: calories)
        let clock = ActiveClock(elapsed: elapsed, pauses: pauses)
        func coverage(_ beats: [HeartRateSample]) -> Double {
            let spans = beats.map { beat in
                let t = clock.active(beat.time)
                return Span(start: t - 30, end: t + 30)
            }
            return Coverage(spans, until: clock.duration).pieces(from: 0, to: clock.duration)
                .reduce(0) { $0 + $1.end - $1.start }
        }
        func seconds(_ samples: [Measured]) -> Double {
            samples.reduce(0) { $0 + $1.span.end - $1.span.start }
        }
        if missingPulse, !live.isEmpty, coverage(live) >= coverage(heartRate) { heartRate = live }
        if missingEnergy, !liveEnergy.isEmpty, seconds(liveEnergy) >= seconds(energy) { energy = liveEnergy }
    }
}
