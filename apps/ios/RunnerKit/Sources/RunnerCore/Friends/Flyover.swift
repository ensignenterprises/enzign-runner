import Foundation

/// People on the same way, played as if they had started at the same moment. It
/// knows only what may be shared: of a hike the mapped trail, and of a run the
/// part that shows.
public struct Flyover: Sendable {
    public struct Flyer: Identifiable, Sendable {
        public let person: SharedOuting.Person
        public let isMe: Bool
        /// Pauses left out.
        public let seconds: Double
        /// Meters along the way at each time. On a loop they go on after a lap.
        fileprivate let times: [Double]
        fileprivate let meters: [Double]
        /// How far they had come by then, there and back.
        fileprivate let come: [Double]
        /// 1 towards the far end of the way, -1 back, and 0 where they turned around.
        fileprivate let directions: [Double]

        public var id: UUID { person.id }
    }

    /// Where someone is at a moment.
    public struct Position: Equatable, Identifiable, Sendable {
        public let id: UUID
        public let place: RouteTrack.Place
        /// Seconds since the one in front was at this place. Nil for that one, and
        /// where the two didn't go the same way.
        public let behind: Double?
        public let isDone: Bool
    }

    /// For the map.
    public let way: [[RouteTrack.Place]]
    public let flyers: [Flyer]
    /// Until the last one is done.
    public let duration: Double
    /// The hills of the first flyer.
    public let strip: ElevationStrip?
    private let length: Double
    private let isLoop: Bool

    /// Hikes on one trail. The first one leads the camera. Nil when nobody shared
    /// where they were.
    public init?(on trail: Trail, _ hikes: [(person: SharedOuting.Person, isMe: Bool, steps: [[(meters: Double, time: Double)]])]) {
        guard let length = trail.places.last?.distance, length > 0 else { return nil }
        let flyers = hikes.compactMap { Flyer($0.person, isMe: $0.isMe, $0.steps, length: length, isLoop: trail.isLoop) }
        var heights: [(time: Double, height: Double)] = []
        if let first = flyers.first, trail.heights.count > 1 {
            heights = zip(first.times, first.meters).map { time, meters in
                let at = Self.lap(meters, length, trail.isLoop) / length * Double(trail.heights.count - 1), low = min(Int(at), trail.heights.count - 2)
                return (time, trail.heights[low] + (trail.heights[low + 1] - trail.heights[low]) * (at - Double(low)))
            }
        }
        self.init(way: [trail.places], length: length, isLoop: trail.isLoop, flyers, heights: heights)
    }

    /// One run alone. Nil without a flyover in it.
    public init?(_ run: SharedOuting) {
        var way: [[RouteTrack.Place]] = [], steps: [[(meters: Double, time: Double)]] = [], heights: [(time: Double, height: Double)] = [], before = 0.0
        // When the line begins, on the clock of the flyover.
        var began = 0.0
        for line in run.route {
            guard let first = line.first, let start = first.time, let end = line.last?.time else { return nil }
            var places: [RouteTrack.Place] = [], last = first.place, part: [(meters: Double, time: Double)] = []
            for moment in line {
                guard let time = moment.time else { return nil }
                before += last.meters(toLatitude: moment.place.latitude, longitude: moment.place.longitude)
                last = moment.place
                last.distance = before
                places.append(last)
                part.append((before, time))
                if let height = moment.height { heights.append((began + time - start, height)) }
            }
            began += end - start
            way.append(places)
            steps.append(part)
        }
        guard before > 0, let flyer = Flyer(run.by, isMe: false, steps, length: before, isLoop: false) else { return nil }
        self.init(way: way, length: before, isLoop: false, [flyer], heights: heights)
    }

    private init?(way: [[RouteTrack.Place]], length: Double, isLoop: Bool, _ flyers: [Flyer], heights: [(time: Double, height: Double)]) {
        guard let duration = flyers.map(\.seconds).max() else { return nil }
        (self.way, self.length, self.isLoop, self.flyers, self.duration) = (way, length, isLoop, flyers, duration)
        strip = ElevationStrip(heights, over: duration)
    }

    // MARK: At a moment

    /// In the order of the flyers.
    public func positions(at time: Double) -> [Position] {
        let front = flyers.max { ($0.come(at: time), -$0.seconds) < ($1.come(at: time), -$1.seconds) }
        return flyers.compactMap { flyer in
            guard let place = place(at: flyer.meters(at: time)) else { return nil }
            return Position(
                id: flyer.id, place: place, behind: front.flatMap { $0.id == flyer.id ? nil : behind(flyer, $0, at: time) }, isDone: time >= flyer.seconds
            )
        }
    }

    /// How long a whole flyover takes to play at normal speed, in seconds.
    static let length = 24.0

    /// The time after playing on for some seconds.
    public func time(after seconds: Double, from time: Double, speed: Double) -> Double {
        min(duration, max(0, time + seconds * speed * duration / Self.length))
    }

    /// Meters along the way between two people who count as at the same place.
    private static let near = 100.0

    private func behind(_ flyer: Flyer, _ front: Flyer, at time: Double) -> Double? {
        // Someone who is done stays as far behind as they were.
        let time = min(time, flyer.seconds), come = flyer.come(at: time), then = front.time(at: come)
        // Two who come from the two ends meet in the middle, and nobody is behind.
        guard flyer.direction(at: time) * front.direction(at: then) >= 0 else { return nil }
        var apart = abs(flyer.meters(at: time) - front.meters(at: then))
        if isLoop {
            apart = apart.truncatingRemainder(dividingBy: length)
            apart = min(apart, length - apart)
        }
        return apart <= Self.near ? max(0, time - then) : nil
    }

    private static func lap(_ meters: Double, _ length: Double, _ isLoop: Bool) -> Double {
        guard isLoop else { return min(max(meters, 0), length) }
        let rest = meters.truncatingRemainder(dividingBy: length)
        return rest < 0 ? rest + length : rest
    }

    private func place(at meters: Double) -> RouteTrack.Place? { RouteTrack.place(at: Self.lap(meters, length, isLoop), in: way) }

    /// Which way someone goes, in degrees clockwise from north. Nil once they are
    /// done, or while they rest.
    fileprivate func heading(of flyer: Flyer, at time: Double) -> Double? {
        guard time < flyer.seconds else { return nil }
        let here = flyer.meters(at: time), come = flyer.come(at: time)
        // Where they are a bit later, so a rest at the top already looks back.
        let next = flyer.meters(at: flyer.time(at: come + 60)), way = next - here
        guard abs(way) > 1, let a = place(at: here - (way > 0 ? 40 : -40)) ?? place(at: here), let b = place(at: here + (way > 0 ? 40 : -40)) else { return nil }
        return a.heading(to: b)
    }
}

extension Flyover.Flyer {
    /// Nil when it doesn't say where they were for long enough.
    fileprivate init?(_ person: SharedOuting.Person, isMe: Bool, _ parts: [[(meters: Double, time: Double)]], length: Double, isLoop: Bool) {
        var times: [Double] = [], meters: [Double] = [], come: [Double] = [], directions: [Double] = [], before = 0.0
        for part in parts where part.count > 1 {
            guard zip(part, part.dropFirst()).allSatisfy({ $0.time <= $1.time }) else { return nil }
            var far = [part[0].meters]
            for step in part.dropFirst() {
                let last = far[far.count - 1]
                guard isLoop else {
                    far.append(step.meters)
                    continue
                }
                // The short way around.
                let moved = (step.meters - last).truncatingRemainder(dividingBy: length)
                far.append(last + (moved > length / 2 ? moved - length : moved < -length / 2 ? moved + length : moved))
            }
            // What is left out takes no time, whatever the file says. Nobody knows
            // where they were then.
            let began = times.last ?? 0
            times += part.map { began + $0.time - part[0].time }
            meters += far
            let here = Self.come(far)
            directions += Self.directions(far, here)
            come += here.map { $0 + before }
            before = come[come.count - 1]
        }
        guard let seconds = times.last, seconds >= 1 else { return nil }
        self.init(person: person, isMe: isMe, seconds: seconds, times: times, meters: meters, come: come, directions: directions)
    }

    /// Meters that GPS moves someone who only waits, or walks around at the top.
    private static let wobble = 30.0

    /// How far someone had come at each place, there and back. Turning around
    /// counts once they really go the other way.
    private static func come(_ meters: [Double]) -> [Double] {
        var turned = meters[0], direction = 0.0, before = 0.0, furthest = 0.0
        return meters.map { here in
            let away = here - turned
            if direction == 0 {
                furthest = max(furthest, abs(away))
                if abs(away) >= wobble { direction = away > 0 ? 1 : -1 }
            } else if away * direction >= furthest {
                furthest = away * direction
            } else if furthest - away * direction >= wobble {
                before += furthest
                turned += direction * furthest
                direction = -direction
                furthest = abs(here - turned)
            }
            return before + furthest
        }
    }

    /// Which way someone goes at each place of one part. What was left out before or
    /// after it says nothing about that. Not everybody turns around at the same
    /// tree, so close to it there is none.
    private static func directions(_ meters: [Double], _ come: [Double]) -> [Double] {
        let reach = 100.0
        return come.map { here in
            let low = max(0, here - reach), high = min(come[come.count - 1], here + reach)
            let moved = value(of: meters, where: come, reach: high) - value(of: meters, where: come, reach: low)
            return high - low < 1 || abs(moved) < (high - low) * 0.45 ? 0 : moved > 0 ? 1 : -1
        }
    }

    /// Of the step they are on.
    fileprivate func direction(at time: Double) -> Double { directions[min(Self.first(in: times, from: time), directions.count - 1)] }

    fileprivate func meters(at time: Double) -> Double { Self.value(of: meters, where: times, reach: time) }
    fileprivate func come(at time: Double) -> Double { Self.value(of: come, where: times, reach: time) }
    /// When they had first come this far.
    fileprivate func time(at far: Double) -> Double { Self.value(of: times, where: come, reach: far) }

    /// Between the two places in a rising list around `target`.
    private static func value(of values: [Double], where rising: [Double], reach target: Double) -> Double {
        let low = first(in: rising, from: target)
        guard low > 0 else { return values[0] }
        guard low < rising.count else { return values[values.count - 1] }
        let width = rising[low] - rising[low - 1]
        return values[low - 1] + (values[low] - values[low - 1]) * (width > 0 ? (target - rising[low - 1]) / width : 1)
    }

    /// The first place in a rising list that isn't before `target`, or its length.
    private static func first(in rising: [Double], from target: Double) -> Int {
        var low = 0, high = rising.count
        while low < high {
            let middle = (low + high) / 2
            if rising[middle] < target { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

extension Trail {
    /// Where one of the owner's hikes was along this trail, measured like what
    /// friends send. Nil when it wasn't on it for long.
    public func steps(along lines: [[RouteTrack.Place]]) -> [[(meters: Double, time: Double)]]? {
        TrailWalk(lines, along: self)?.hiding { _ in false }?.moments(atMost: 200).map { $0.map { ($0.meters, $0.time) } }
    }
}

/// Looks at everybody in a flyover from behind the first one, and from further
/// away when they are far apart.
public struct FlyoverCamera: Equatable, Sendable {
    public private(set) var latitude = 0.0
    public private(set) var longitude = 0.0
    /// Degrees clockwise from north.
    public private(set) var heading = 0.0
    /// How far away the camera is.
    public private(set) var meters: Double
    private let closest: Double

    public init(_ flyover: Flyover) {
        closest = min(max((flyover.way.last?.last?.distance ?? 0) / 6, 600), 5000)
        meters = closest
        jump(to: 0, in: flyover)
    }

    /// Goes straight there, for scrubbing.
    public mutating func jump(to time: Double, in flyover: Flyover) { move(to: time, in: flyover, seconds: nil) }

    /// Moves on by some seconds of playing.
    public mutating func follow(_ time: Double, in flyover: Flyover, seconds: Double) { move(to: time, in: flyover, seconds: seconds) }

    private mutating func move(to time: Double, in flyover: Flyover, seconds: Double?) {
        let places = flyover.positions(at: time).map(\.place)
        guard let first = places.first else { return }
        // From the first one, because a way can cross the line where degrees jump.
        let count = Double(places.count)
        let middle = RouteTrack.Place(
            latitude: places.reduce(0) { $0 + $1.latitude } / count,
            longitude: first.longitude + places.reduce(0) { $0 + RouteTrack.Place.across(from: first.longitude, to: $1.longitude) } / count
        )
        (latitude, longitude) = (middle.latitude, middle.longitude)
        // The map shows about half as many meters to each side.
        let apart = places.map { middle.meters(toLatitude: $0.latitude, longitude: $0.longitude) }.max() ?? 0, away = min(max(closest, apart * 4), 40_000)
        guard let seconds else {
            meters = away
            heading = flyover.heading(of: flyover.flyers[0], at: time) ?? heading
            return
        }
        meters += (away - meters) * (1 - exp(-seconds / 0.5))
        if let target = flyover.heading(of: flyover.flyers[0], at: time) { heading = ChaseCamera.turned(heading, to: target, seconds: seconds) }
    }
}
