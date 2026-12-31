/// A recording turned into curves over running time.
struct Tracks: Sendable {
    let duration: Double
    let distance: Curve
    /// False when only the total distance is known.
    let canPlaceDistance: Bool
    /// See `DistanceTrack.stretch`.
    let distanceStretch: Double
    /// Pauses as a running time and a length.
    let pauses: [(at: Double, length: Double)]
    let elevation: Elevation?
    let energySource: RunAnalysis.EnergySource?
    /// Rests during a hike, in running time. Empty for runs.
    let stops: [Span]
    /// Without distance or GPS for minutes, so nobody knows whether it was a rest.
    private let unknown: [Span]
    private let activity: Activity
    private let cost: MovingCost
    private let heartRate: HeartRateTrack
    private let energy: Curve
    private let energyCoverage: Coverage

    init(_ recording: RunRecording, bodyMass: Double?) {
        let cost = MovingCost(activity: recording.activity)
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        let duration = clock.duration
        let route = recording.cleanRoute(clock)
        let track = DistanceTrack(recording, route: route, clock: clock)
        let distance = track.curve
        (self.cost, activity, unknown) = (cost, recording.activity, track.unknown)
        self.duration = duration
        self.distance = distance
        canPlaceDistance = track.isMeasured
        distanceStretch = track.stretch
        pauses = clock.pauses.map { (clock.active($0.start), $0.end - $0.start) }
        let stops = recording.activity == .hike && track.isMeasured ? Self.stops(in: distance, until: duration, without: track.unknown) : []
        self.stops = stops

        heartRate = HeartRateTrack(Self.beats(of: recording, clock).map { HeartRateSample(time: $0.active, bpm: $0.bpm) }, duration: duration)

        let elevation = track.isMeasured ? Self.elevation(
            of: route, Part(start: (0, 0), end: (distance.last, duration)), distance: distance, clock: clock, barometerAccuracy: recording.barometerAccuracy
        ) : nil
        self.elevation = elevation

        let burned = clock.active(recording.energy.filter { $0.amount > 0 })
        let coverage = Coverage(burned.map(\.span), joining: 60, until: duration)
        // Resting may record nothing, which is right and not a gap.
        if !burned.isEmpty, coverage.covers(from: 0, to: duration, share: Self.enoughEnergy, ignoring: stops) {
            energy = Curve.runningTotal(of: burned, until: duration)
            energyCoverage = coverage
            energySource = .recorded
        } else if let bodyMass, bodyMass > 0, distance.last > 0 {
            energy = Self.estimatedEnergy(bodyMass: bodyMass, distance: distance, elevation: elevation, cost: cost)
            energyCoverage = Coverage([Span(start: 0, end: duration)], until: duration)
            energySource = .estimated
        } else {
            energy = Curve()
            energyCoverage = Coverage([], until: duration)
            energySource = nil
        }
    }

    /// The share of a stretch that needs calorie readings before it gets a number.
    private static let enoughEnergy = 0.9

    func stretch(from start: Double, to end: Double) -> Stretch {
        // Standing still after the last meter still counts as running time.
        stretch(from: start, to: end, between: start <= 0 ? 0 : distance.position(of: start), and: end >= distance.last ? duration : distance.position(of: end))
    }

    /// A part of the way, such as a line on a map.
    struct Part: Sendable {
        /// Running seconds from the start of the run, and plain meters. See `measure`.
        var start: (distance: Double, time: Double), end: (distance: Double, time: Double)
        var length: Double { end.distance - start.distance }

        /// The readings that were made in it, from all with their running times.
        /// Those alone can't tell when a pause is right where the part begins or
        /// ends: the last reading before it can be from somewhere hidden.
        fileprivate func own<Reading>(_ all: [(reading: Reading, time: Double, active: Double)], _ pauses: [(span: Span, active: Double)]) -> [Reading] {
            let first = pauses.last { abs($0.active - start.time) < 1e-6 }?.span.end ?? -.infinity
            let last = pauses.first { abs($0.active - end.time) < 1e-6 }?.span.start ?? .infinity
            return all.filter { $0.active >= start.time && $0.active <= end.time && $0.time >= first && $0.time <= last }.map(\.reading)
        }
    }

    /// Each part by its own times, with heights from its beginning on, and as if
    /// nothing else was recorded. Smoothing would mix in what is around it, which
    /// may be hidden. So may a stop right where it begins, or a part of a rest.
    ///
    /// The meters are plain: divided by `distanceStretch`, which comes from the
    /// whole run.
    func measure(_ recording: RunRecording, _ parts: [Part]) -> [(stretch: Stretch, elevation: Elevation?)] {
        let clock = ActiveClock(elapsed: max(0, recording.elapsed), pauses: recording.pauses)
        let pauses = clock.pauses.map { (span: $0, active: clock.active($0.start)) }
        let route = recording.cleanRoute(clock).map { (reading: $0, time: $0.time, active: clock.active($0.time)) }
        let distance = distanceStretch == 1 ? distance : distance.scaled(by: 1 / distanceStretch)
        let beats = Self.beats(of: recording, clock).map { (reading: HeartRateSample(time: $0.active, bpm: $0.bpm), time: $0.time, active: $0.active) }
        return parts.map { part in
            let from = part.start.time, to = part.end.time, pulse = HeartRateTrack(part.own(beats, pauses), duration: duration).stats(from: from, to: to)
            let rests = activity == .hike ? Self.stops(in: distance, from: from, until: to, without: unknown) : []
            let elevation = Self.elevation(of: part.own(route, pauses), part, distance: distance, clock: clock, barometerAccuracy: recording.barometerAccuracy)
            let stretch = Stretch(
                start: part.start.distance, end: part.end.distance, time: to - from, movingTime: to - from - Coverage.overlap(rests, from: from, to: to),
                averageHeartRate: pulse?.average, maxHeartRate: pulse?.highest,
                // Too short to say anything about.
                gain: elevation?.climb(from: 0, to: part.length).gain ?? (part.length < 2 * Elevation.step ? 0 : nil)
            )
            return (stretch, elevation)
        }
    }

    /// The good readings, oldest first, with their running times.
    private static func beats(of recording: RunRecording, _ clock: ActiveClock) -> [(time: Double, active: Double, bpm: Double)] {
        recording.heartRate
            .filter { $0.bpm > 0 && $0.time >= 0 && $0.time <= recording.elapsed && !clock.isPaused(at: $0.time) }
            .sorted { $0.time < $1.time }
            .map { ($0.time, clock.active($0.time), $0.bpm) }
    }

    private func stretch(from start: Double, to end: Double, between from: Double, and to: Double) -> Stretch {
        let climb = elevation?.climb(from: start, to: end)
        let pulse = heartRate.stats(from: from, to: to)
        return Stretch(
            start: start, end: end, time: to - from,
            movingTime: to - from - Coverage.overlap(stops, from: from, to: to),
            averageHeartRate: pulse?.average, maxHeartRate: pulse?.highest,
            energy: energySource != nil
                && energyCoverage.covers(from: from, to: to, share: Self.enoughEnergy, ignoring: stops)
                ? energy.value(at: to) - energy.value(at: from) : nil,
            gain: climb?.gain, loss: climb?.loss,
            grade: elevation.flatMap { end > start ? ($0.height(at: end) - $0.height(at: start)) / (end - start) : nil },
            flatDistance: elevation?.flatDistance(from: start, to: end, cost: cost)
        )
    }

    func chartPoint(at position: Double) -> ChartPoint {
        chartPoint(at: position, time: distance.position(of: position))
    }

    /// Someone resting stays in one position while the readings go on.
    func chartPoint(at position: Double, time: Double) -> ChartPoint {
        let elevation = elevation.flatMap { $0.isMeasured(at: position) ? $0 : nil }
        return ChartPoint(
            distance: position, time: time,
            speed: rate(of: distance, around: time, reach: 10),
            altitude: elevation?.altitude(at: position),
            grade: elevation.map { $0.grades[min(max(Int(position / Elevation.step), 0), $0.grades.count - 1)] },
            heartRate: heartRate.stats(from: time, to: time)?.average,
            energyRate: energyCoverage.covers(from: time, to: time, share: 1)
                ? rate(of: energy, around: time, reach: 30) * 60 : nil
        )
    }

    private func rate(of curve: Curve, around time: Double, reach: Double) -> Double {
        let from = max(0, time - reach), to = min(duration, time + reach)
        return to > from ? (curve.value(at: to) - curve.value(at: from)) / (to - from) : 0
    }

    /// Uses the barometer alone when it covers the run. Going from one source to
    /// the other in the middle would look like a hill.
    private static func elevation(
        of route: [RoutePoint], _ part: Part, distance: Curve, clock: ActiveClock, barometerAccuracy: Double?
    ) -> Elevation? {
        let points = route.filter(\.hasAltitude)
        func isFromBarometer(_ point: RoutePoint) -> Bool { barometerAccuracy.map { point.altitudeAccuracy <= $0 } ?? false }
        if let elevation = elevation(
            of: points.filter(isFromBarometer), part, distance: distance, clock: clock, noise: Elevation.barometerNoise
        ) { return elevation }
        let accuracies = points.filter { !isFromBarometer($0) }.map(\.altitudeAccuracy).sorted()
        guard !accuracies.isEmpty else { return nil }
        let noise = Elevation.gpsNoise(accuracy: accuracies[accuracies.count / 2])
        return elevation(of: points, part, distance: distance, clock: clock, noise: noise)
    }

    /// Nil when a long part of the run has no altitude. Filling it in would
    /// turn unknown hills into flat ground.
    private static func elevation(
        of points: [RoutePoint], _ part: Part, distance: Curve, clock: ActiveClock, noise: Double
    ) -> Elevation? {
        var height = Curve(), lifts: [(at: Double, meters: Double)] = [], lift = 0.0, last: RoutePoint?
        let parts = Dictionary(grouping: points) { point in clock.pauses.count { $0.end <= point.time } }
        for number in parts.keys.sorted() {
            let steady = withoutSpikes(parts[number] ?? [])
            // Taking a cable car during a pause isn't climbing. Nor is what
            // happened next to it without any readings.
            if let last, let first = steady.first, abs(first.altitude - last.altitude) >= noise {
                lift += first.altitude - last.altitude
                lifts.append((distance.value(at: clock.active(last.time)) - part.start.distance, lift))
            }
            for point in steady { height.append(clock.active(point.time), point.altitude - lift) }
            last = steady.last
        }
        let total = part.length
        let places = height.x.map { distance.value(at: $0) - part.start.distance }
        guard places.count >= 2, let first = places.first, let last = places.last,
              max(first, total - last) <= min(200, total * 0.1) else { return nil }
        let gaps = zip(places, places.dropFirst()).filter { $1 - $0 > 50 }.map { Span(start: $0, end: $1) }
        guard gaps.allSatisfy({ $0.end - $0.start <= min(500, total * 0.1) }) else { return nil }
        return Elevation(totalDistance: total, noise: noise, gaps: gaps, lifts: lifts) { height.value(at: distance.position(of: part.start.distance + $0)) }
    }

    /// Each height becomes the middle one of five in a row. A phone sometimes
    /// sends one or two that are far off, up to a kilometer.
    private static func withoutSpikes(_ points: [RoutePoint]) -> [RoutePoint] {
        guard points.count >= 5 else { return points }
        return points.indices.map { index in
            let start = min(max(index - 2, 0), points.count - 5), near = points[start..<(start + 5)]
            var point = points[index]
            // Further apart, they can be on different sides of a hill.
            if points[start + 4].time - points[start].time <= 15 { point.altitude = near.map(\.altitude).sorted()[2] }
            return point
        }
    }

    /// A minute, less the seconds at each end that are partly moving.
    private static let shortestStop = 58.0

    /// Rests of a minute or more. Hikers rarely pause their watch for one.
    private static func stops(in distance: Curve, from begin: Double = 0, until end: Double, without unknown: [Span]) -> [Span] {
        func moved(_ start: Double, _ end: Double) -> Double { distance.value(at: end) - distance.value(at: start) }
        var stops: [Span] = []
        for start in stride(from: begin, to: end, by: 1) {
            let stop = min(start + 1, end)
            guard moved(start, stop) < 0.2 * (stop - start) else { continue }
            // Shuffling a step doesn't end a rest, but slow climbing isn't one.
            if let last = stops.last, start - last.end <= 3, moved(last.end, start) < 1 {
                stops[stops.count - 1].end = stop
            } else {
                stops.append(Span(start: start, end: stop))
            }
        }
        return stops.filter { $0.end - $0.start >= shortestStop && moved($0.start, $0.end) < 0.2 * ($0.end - $0.start) }
            .flatMap { Coverage.cut(unknown, from: $0) }
            .filter { $0.end - $0.start >= shortestStop }
    }

    private static func estimatedEnergy(
        bodyMass: Double, distance: Curve, elevation: Elevation?, cost: MovingCost
    ) -> Curve {
        var curve = Curve()
        curve.append(0, 0)
        guard let elevation else {
            for (time, meters) in zip(distance.x, distance.y) {
                curve.append(time, cost.kilocalories(flatDistance: meters, bodyMass: bodyMass))
            }
            return curve
        }
        var flat = 0.0
        for (index, grade) in elevation.grades.enumerated() {
            let from = elevation.positions[index], to = elevation.positions[index + 1]
            flat += (to - from) * cost.comparedToFlat(grade: grade)
            curve.append(distance.position(of: to), cost.kilocalories(flatDistance: flat, bodyMass: bodyMass))
        }
        return curve
    }
}
