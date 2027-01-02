import Foundation

/// Records a run or hike from the phone's sensors. It is nothing more than the
/// sum of its events, so reading them back from disk after a crash gives
/// exactly the run that was on screen.
public struct RunRecorder: Sendable {
    /// Times are in seconds from the start.
    public enum Event: Codable, Equatable, Sendable {
        case started(Activity, at: Date)
        case location(RoutePoint)
        case watch(WatchUpdate)
        /// Meters from the barometer. It counts from zero again each time the
        /// sensor starts, so each start is its own session.
        case height(Double, session: Int, time: Double)
        case paused(time: Double)
        case resumed(time: Double)
        case finished(time: Double)
    }

    public enum State: Equatable, Sendable {
        case recording, paused, finished
    }

    public let activity: Activity
    public let startedAt: Date
    public private(set) var state = State.recording
    /// Meters.
    public private(set) var distance = 0.0
    /// Meters climbed so far. Nil without a barometer: GPS height jumps around
    /// too much to count while running.
    public var climb: Double? { climbs?.meters }
    /// The way so far, for the map. Full pieces never change again, so a map
    /// only has to redraw the last one.
    public private(set) var trail: [[RouteTrack.Place]] = []
    /// The time of the newest event.
    public private(set) var lastTime = 0.0

    public private(set) var watch = WatchReadings()
    private var route: [RoutePoint] = []
    private var pieces: [Measured] = []
    private var pauses: [Span] = []
    private var pausedAt: Double?
    private var sessions: [Int: Curve] = [:]

    /// The newest believable point, and the one distance was last counted from.
    private var newest: RoutePoint?
    private var counted: RoutePoint?
    /// When the runner was last still next to `counted`.
    private var stillUntil = 0.0
    /// Points too far away to have been reached.
    private var strays: [RoutePoint] = []
    private var climbs: ClimbCounter?

    public init(_ activity: Activity, startedAt: Date) {
        self.activity = activity
        self.startedAt = startedAt
    }

    /// Nil when the events don't begin with a start.
    public init?(_ events: some Sequence<Event>) {
        var events = events.makeIterator()
        guard case .started(let activity, let date) = events.next() else { return nil }
        self.init(activity, startedAt: date)
        while let event = events.next() { apply(event) }
    }

    public mutating func apply(_ event: Event) {
        guard state != .finished else { return }
        switch event {
        case .started:
            break
        case .watch(let update):
            if state == .recording { watch.receive(update, since: startedAt) }
        case .location(let point):
            // GPS can repeat an old position when it starts.
            guard point.isUsable, point.altitude.isFinite, point.time >= 0, point.time > route.last?.time ?? -1
            else { return }
            lastTime = max(lastTime, point.time)
            // Kept during a pause too. Sharing uses them to hide home.
            route.append(point)
            // After going on, the first position can still be one from the pause.
            if state == .recording, point.time >= pauses.last?.end ?? 0 { follow(point) }
        case .height(let meters, let session, let time):
            guard time >= 0, meters.isFinite else { return }
            lastTime = max(lastTime, time)
            sessions[session, default: Curve()].append(time, meters)
            if state == .recording { climbs = climbs ?? ClimbCounter(); climbs?.add(meters, at: time) }
        case .paused(let time):
            guard state == .recording else { return }
            lastTime = max(lastTime, time)
            countRest()
            climbs?.stop()
            state = .paused
            pausedAt = lastTime
        case .resumed(let time):
            guard state == .paused, let pausedAt else { return }
            lastTime = max(lastTime, time)
            pauses.append(Span(start: pausedAt, end: lastTime))
            self.pausedAt = nil
            state = .recording
            watch.resume(at: lastTime)
            // Whatever happened during the pause isn't part of the run.
            (newest, counted, strays) = (nil, nil, [])
        case .finished(let time):
            lastTime = max(lastTime, time)
            if let pausedAt { pauses.append(Span(start: pausedAt, end: lastTime)) } else { countRest(); climbs?.stop() }
            pausedAt = nil
            state = .finished
        }
    }

    /// Running seconds, pauses left out.
    public func time(at date: Date) -> Double {
        let elapsed = state == .finished ? lastTime : max(lastTime, date.timeIntervalSince(startedAt))
        let paused = pauses.reduce(0) { $0 + $1.end - $1.start }
        return max(0, (pausedAt ?? elapsed) - paused)
    }

    /// Running seconds up to the newest event. After a crash, the clock says
    /// nothing about the run.
    public var measuredTime: Double { time(at: startedAt.addingTimeInterval(lastTime)) }

    /// Meters per second over about the last 20 seconds. Nil when standing
    /// still, paused, or without a recent position.
    public func speed(at date: Date) -> Double? {
        let now = date.timeIntervalSince(startedAt), resumed = pauses.last?.end ?? 0
        guard state == .recording, let last = pieces.last, last.span.start >= resumed,
              let newest, let counted, now - newest.time <= 10 else { return nil }
        var meters = 0.0, from = last.span.end
        for piece in pieces.reversed() {
            guard piece.span.start >= resumed, last.span.end - from < 20 else { break }
            meters += piece.amount
            from = piece.span.start
        }
        guard last.span.end - from >= 5 else { return nil }
        let speed = meters / (last.span.end - from)
        // A slow walker with weak GPS needs a while for the next step, but
        // gets further away in the meantime. Someone standing still doesn't.
        let waited = newest.time - counted.time
        return waited > 10 && counted.distance(to: newest) < 0.3 * speed * waited ? nil : speed
    }

    /// The run so far, ready to analyze.
    public func recording() -> RunRecording {
        RunRecording(
            activity: activity, startedAt: startedAt, elapsed: lastTime,
            totalDistance: distance > 0 ? distance : nil,
            route: withBarometer(route), barometerAccuracy: Self.barometerAccuracy, distance: pieces,
            energy: watch.energy, heartRate: watch.beats,
            pauses: pauses + (pausedAt.map { [Span(start: $0, end: lastTime)] } ?? [])
        )
    }

    /// What to add before going on after the app was closed. Nobody measured
    /// the time in between, so it counts as a pause.
    public func events(resumingAt date: Date) -> [Event] {
        let time = max(lastTime, date.timeIntervalSince(startedAt))
        switch state {
        case .recording: return [.paused(time: lastTime), .resumed(time: time)]
        case .paused: return [.resumed(time: time)]
        case .finished: return []
        }
    }

    /// Seconds to add to the phone's clock when it was set back while the app
    /// was closed. Otherwise every new position would seem older than the run.
    public func clockCorrection(at date: Date) -> Double {
        max(0, lastTime - date.timeIntervalSince(startedAt))
    }

    /// The next free barometer session.
    public var nextSession: Int { (sessions.keys.max() ?? -1) + 1 }

    // MARK: Distance

    private mutating func follow(_ point: RoutePoint) {
        guard let newest, let counted else { return begin(at: point) }
        guard Self.isReachable(point, from: newest) else {
            // One wild point is a GPS error. Several that agree with each other
            // mean the earlier position was the wrong one.
            strays = strays.last.map { Self.isReachable(point, from: $0) } == true ? strays + [point] : [point]
            if strays.count == 5 { begin(at: point) }
            return
        }
        strays = []
        self.newest = point
        let moved = counted.distance(to: point)
        // GPS wobbles while standing still, so distance counts in steps of
        // 10 m or the accuracy, whichever is longer.
        if moved >= max(10, point.accuracy) {
            count(moved, to: point)
        } else if moved < 3 {
            stillUntil = point.time
        }
        draw(point)
    }

    /// Starts a new line without counting the way to it.
    private mutating func begin(at point: RoutePoint) {
        (newest, counted, stillUntil, strays) = (point, point, point.time, [])
        trail.append([])
        draw(point)
    }

    /// The last few meters before a pause or the finish.
    private mutating func countRest() {
        guard let newest, let counted, newest.time > counted.time else { return }
        count(counted.distance(to: newest), to: newest)
    }

    private mutating func count(_ moved: Double, to point: RoutePoint) {
        guard let counted, moved > 0 else { return }
        // A rest before these meters isn't part of them.
        let start = stillUntil - counted.time >= 10 ? stillUntil : counted.time
        pieces.append(Measured(start: start, end: point.time, amount: moved))
        distance += moved
        (self.counted, stillUntil) = (point, point.time)
    }

    private mutating func draw(_ point: RoutePoint) {
        let place = RouteTrack.Place(
            latitude: point.latitude, longitude: point.longitude, distance: distance,
            time: time(at: startedAt.addingTimeInterval(point.time))
        )
        trail[trail.count - 1].append(place)
        if trail[trail.count - 1].count == 200 { trail.append([place]) }
    }

    /// Nobody runs faster than 12 m/s.
    private static func isReachable(_ point: RoutePoint, from other: RoutePoint) -> Bool {
        other.distance(to: point) <= 12 * (point.time - other.time)
    }

    // MARK: Height

    /// Marks a height as coming from the barometer, also in Apple Health.
    public static let barometerAccuracy = 3.0

    /// The barometer knows small changes in height well and GPS knows the
    /// height itself roughly, so this moves each session's line to where GPS
    /// puts it on average.
    private func withBarometer(_ route: [RoutePoint]) -> [RoutePoint] {
        var route = route
        for index in route.indices where route[index].altitudeAccuracy > 0 {
            route[index].altitudeAccuracy = max(route[index].altitudeAccuracy, Self.barometerAccuracy + 1)
        }
        for line in sessions.values {
            guard let first = line.x.first, let last = line.x.last else { continue }
            let covered = route.indices.filter { first - 5 <= route[$0].time && route[$0].time <= last + 5 }
            let offsets = covered.filter { route[$0].hasAltitude }
                .map { route[$0].altitude - line.value(at: route[$0].time) }.sorted()
            guard !offsets.isEmpty else { continue }
            let offset = offsets[offsets.count / 2]
            for index in covered {
                route[index].altitude = line.value(at: route[index].time) + offset
                route[index].altitudeAccuracy = Self.barometerAccuracy
            }
        }
        return route
    }
}
