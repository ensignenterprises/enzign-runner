/// Meters climbed so far, from a barometer in a pocket during a run. Wind and
/// steps move each reading by a meter or so, and counting those adds up to
/// hundreds of meters on flat ground.
struct ClimbCounter: Sendable {
    /// Seconds of readings that are averaged.
    private static let window = 30.0

    private var recent: [(time: Double, meters: Double)] = []
    private var done = 0.0
    /// The top of the climb under way, or the lowest place since the last one.
    private var turn: Double?
    private var foot: Double?

    var meters: Double {
        guard let foot, let turn else { return done }
        return done + turn - foot
    }

    mutating func add(_ meters: Double, at time: Double) {
        recent.append((time, meters))
        recent.removeAll { $0.time < time - Self.window }
        follow(average(since: time - Self.window))
    }

    /// Before a pause or the finish. What comes next stands alone.
    mutating func stop() {
        // The average is some seconds behind.
        if let last = recent.last { follow(average(since: last.time - 5)) }
        (done, recent, turn, foot) = (meters, [], nil, nil)
    }

    private func average(since start: Double) -> Double {
        let part = recent.filter { $0.time >= start }
        return part.reduce(0) { $0 + $1.meters } / Double(part.count)
    }

    /// As in `Elevation.turns`: a climb begins and ends only after a change that
    /// is bigger than the noise.
    private mutating func follow(_ height: Double) {
        guard let turn else { return self.turn = height }
        if let foot {
            if height > turn {
                self.turn = height
            } else if turn - height >= Elevation.barometerNoise {
                (done, self.turn, self.foot) = (done + turn - foot, height, nil)
            }
        } else if height < turn {
            self.turn = height
        } else if height - turn >= Elevation.barometerNoise {
            (foot, self.turn) = (turn, height)
        }
    }
}
