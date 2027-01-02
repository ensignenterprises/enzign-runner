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
    /// Keep workout-linked data. When live and synced readings cover different
    /// parts of an outing, use both without adding overlapping energy twice.
    public mutating func recoverWatchData(live: [HeartRateSample], energy liveEnergy: [Measured],
                                          pulse: [Measured], calories: [Measured]) {
        let missingPulse = heartRate.isEmpty, missingEnergy = energy.isEmpty
        fillMissingWatchData(pulse: pulse, calories: calories)
        if missingPulse, !live.isEmpty {
            var seen = Set<Double>()
            heartRate = (live + heartRate).filter { seen.insert($0.time).inserted }.sorted { $0.time < $1.time }
        }
        guard missingEnergy, !liveEnergy.isEmpty else { return }
        func seconds(_ samples: [Measured]) -> Double {
            samples.reduce(0) { $0 + $1.span.end - $1.span.start }
        }
        // Both series are chronological and internally disjoint. Start with
        // the fuller one and take only whole intervals in its gaps.
        let (primary, extra) = seconds(liveEnergy) >= seconds(energy) ? (liveEnergy, energy) : (energy, liveEnergy)
        var next = 0
        let gaps = extra.filter { item in
            while next < primary.count, primary[next].span.end <= item.span.start { next += 1 }
            return next == primary.count || primary[next].span.start >= item.span.end
        }
        energy = (primary + gaps).sorted { $0.span.start < $1.span.start }
    }
}
