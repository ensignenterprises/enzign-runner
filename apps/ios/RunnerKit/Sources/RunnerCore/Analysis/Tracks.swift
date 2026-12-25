/// A recording turned into curves over running time.
struct Tracks: Sendable {
    let duration: Double
    let distance: Curve
    let heartRate: Curve
    let elevation: Elevation?
    let energy: Curve
    let energySource: RunAnalysis.EnergySource?

    init(_ recording: RunRecording, bodyMass: Double?) {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        duration = clock.duration
        let route = recording.route
            .filter { $0.isUsable && $0.time >= 0 && $0.time <= recording.elapsed && !clock.isPaused(at: $0.time) }
            .sorted { $0.time < $1.time }
        let distance = Self.distance(recording, route: route, clock: clock)
        self.distance = distance

        var heartRate = Curve()
        for sample in recording.heartRate.sorted(by: { $0.time < $1.time })
        where sample.bpm > 0 && sample.time >= 0 && sample.time <= recording.elapsed && !clock.isPaused(at: sample.time) {
            heartRate.append(clock.active(sample.time), sample.bpm)
        }
        self.heartRate = heartRate

        var height = Curve()
        for point in route where point.hasAltitude {
            height.append(clock.active(point.time), point.altitude)
        }
        let elevation = height.x.count < 2 ? nil : Elevation(totalDistance: distance.last) {
            height.value(at: distance.position(of: $0))
        }
        self.elevation = elevation

        let recorded = Curve.runningTotal(of: clock.active(recording.energy), until: clock.duration)
        if recorded.last > 0 {
            energy = recorded
            energySource = .recorded
        } else if let bodyMass, bodyMass > 0, distance.last > 0 {
            energy = Self.estimatedEnergy(bodyMass: bodyMass, distance: distance, elevation: elevation)
            energySource = .estimated
        } else {
            energy = Curve()
            energySource = nil
        }
    }

    func stretch(from start: Double, to end: Double) -> Stretch {
        let from = start <= 0 ? 0 : distance.position(of: start)
        // Standing still after the last meter still counts as running time.
        let to = end >= distance.last ? duration : distance.position(of: end)
        let climb = elevation?.climb(from: start, to: end)
        let pulse = pulse(from: from, to: to)
        return Stretch(
            start: start, end: end, time: to - from,
            averageHeartRate: pulse?.average, maxHeartRate: pulse?.highest,
            energy: energySource == nil ? nil : energy.value(at: to) - energy.value(at: from),
            gain: climb?.gain, loss: climb?.loss,
            grade: elevation.flatMap { end > start ? ($0.height(at: end) - $0.height(at: start)) / (end - start) : nil },
            flatDistance: elevation?.flatDistance(from: start, to: end)
        )
    }

    func chartPoint(at position: Double) -> ChartPoint {
        let time = distance.position(of: position)
        return ChartPoint(
            distance: position, time: time,
            speed: rate(of: distance, around: time, reach: 10),
            altitude: elevation?.height(at: position),
            grade: elevation.map { $0.grades[min(max(Int(position / Elevation.step), 0), $0.grades.count - 1)] },
            heartRate: pulse(from: time, to: time)?.average,
            energyRate: energySource == nil ? nil : rate(of: energy, around: time, reach: 30) * 60
        )
    }

    /// Nil when the nearest reading is more than 30 seconds away.
    private func pulse(from start: Double, to end: Double) -> (average: Double, highest: Double)? {
        let near = zip(heartRate.x, heartRate.y).filter { $0.0 >= start - 30 && $0.0 <= end + 30 }
        guard let closest = near.map(\.1).max() else { return nil }
        let inside = near.filter { $0.0 >= start && $0.0 <= end }.map(\.1).max()
        return (heartRate.mean(from: start, to: end), inside ?? closest)
    }

    private func rate(of curve: Curve, around time: Double, reach: Double) -> Double {
        let from = max(0, time - reach), to = min(duration, time + reach)
        return to > from ? (curve.value(at: to) - curve.value(at: from)) / (to - from) : 0
    }

    /// The device's own distance is better than GPS because it also uses steps,
    /// but some devices save it in pieces too long to place hills with.
    private static func distance(_ recording: RunRecording, route: [RoutePoint], clock: ActiveClock) -> Curve {
        let samples = recording.distance.filter { $0.amount > 0 }
        let lengths = samples.map { $0.span.end - $0.span.start }.sorted()
        let isDetailed = !lengths.isEmpty && lengths[lengths.count / 2] <= 15
        let measured = Curve.runningTotal(of: clock.active(samples), until: clock.duration)
        if isDetailed && measured.last > 0 { return fit(measured, to: recording.totalDistance) }

        let traced = traced(route, clock: clock)
        if traced.last > 0 { return fit(traced, to: recording.totalDistance ?? (measured.last > 0 ? measured.last : nil)) }
        if measured.last > 0 { return fit(measured, to: recording.totalDistance) }

        // Only a total: assume an even pace.
        var even = Curve()
        even.append(0, 0)
        even.append(clock.duration, max(0, recording.totalDistance ?? 0))
        return even
    }

    private static func traced(_ route: [RoutePoint], clock: ActiveClock) -> Curve {
        var curve = Curve()
        curve.append(0, 0)
        guard var previous = route.first else { return curve }
        var total = 0.0
        curve.append(clock.active(previous.time), 0)
        for point in route.dropFirst() where point.time > previous.time {
            if clock.hasPause(from: previous.time, to: point.time) {
                previous = point
                curve.append(clock.active(point.time), total)
                continue
            }
            let moved = previous.distance(to: point)
            // Nobody runs faster than 12 m/s, so this is a GPS jump.
            guard moved / (point.time - previous.time) <= 12 else { continue }
            total += moved
            curve.append(clock.active(point.time), total)
            previous = point
        }
        curve.append(clock.duration, total)
        return curve
    }

    private static func fit(_ curve: Curve, to total: Double?) -> Curve {
        guard let total, total > 0, curve.last > 0 else { return curve }
        return curve.scaled(by: total / curve.last)
    }

    private static func estimatedEnergy(bodyMass: Double, distance: Curve, elevation: Elevation?) -> Curve {
        var curve = Curve()
        curve.append(0, 0)
        guard let elevation else {
            for (time, meters) in zip(distance.x, distance.y) {
                curve.append(time, RunningCost.kilocalories(flatDistance: meters, bodyMass: bodyMass))
            }
            return curve
        }
        var flat = 0.0
        for (index, grade) in elevation.grades.enumerated() {
            let from = elevation.positions[index], to = elevation.positions[index + 1]
            flat += (to - from) * RunningCost.comparedToFlat(grade: grade)
            curve.append(distance.position(of: to), RunningCost.kilocalories(flatDistance: flat, bodyMass: bodyMass))
        }
        return curve
    }
}
