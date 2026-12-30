import Foundation

/// Follows the runner in a replay from behind. It turns slower than the runner
/// does, so a sharp corner doesn't spin the map.
public struct ChaseCamera: Equatable, Sendable {
    /// What the camera looks at.
    public private(set) var latitude: Double
    public private(set) var longitude: Double
    /// Degrees clockwise from north.
    public private(set) var heading: Double
    /// How far away the camera is. A long way plays faster, so it's seen from further.
    public let meters: Double

    /// The first moment with a place, which can be well into the run.
    private let first: RunReplay.Moment

    /// Where the camera waited during a GPS gap, and how much of the way back
    /// to the runner is left.
    private var waited: RouteTrack.Place?
    private var left = 0.0

    /// The fastest turn, in degrees a second.
    static let fastestTurn = 90.0

    /// Starts at the first place there is. Without the meters that are played,
    /// such as those of one hill, it is the whole run.
    public init(_ replay: RunReplay, over meters: Double? = nil) {
        let start = replay.track.lines[0][0]
        var first = replay.moment(at: start.time)
        first.place = start
        self.first = first
        latitude = start.latitude
        longitude = start.longitude
        heading = first.heading ?? 0
        self.meters = min(max((meters ?? replay.moment(at: replay.duration).distance) / 6, 600), 5000)
    }

    /// Goes straight there, for scrubbing. Stays put in a gap, but before the
    /// first place it goes to where the runner will turn up.
    public mutating func jump(to moment: RunReplay.Moment) {
        waited = nil
        let moment = moment.place == nil && moment.time < first.time ? first : moment
        guard let place = moment.place else { return }
        (latitude, longitude) = (place.latitude, place.longitude)
        heading = moment.heading ?? heading
    }

    /// Moves on by some seconds of playing. Waits in a gap, then glides to
    /// where the runner turns up.
    public mutating func follow(_ moment: RunReplay.Moment, seconds: Double) {
        guard let place = moment.place else {
            waited = RouteTrack.Place(latitude: latitude, longitude: longitude, distance: 0, time: 0)
            left = 1
            return
        }
        var center = place
        if let from = waited {
            left *= exp(-seconds / 0.3)
            if left < 0.01 { waited = nil } else { center = place.moved(left, towards: from) }
        }
        (latitude, longitude) = (center.latitude, center.longitude)

        if let target = moment.heading { heading = Self.turned(heading, to: target, seconds: seconds) }
    }

    /// The heading after turning towards another one for some seconds.
    static func turned(_ heading: Double, to target: Double, seconds: Double) -> Double {
        // The short way around, from -180 to 180.
        let turn = (target - heading + 540).truncatingRemainder(dividingBy: 360) - 180
        let most = fastestTurn * seconds
        let eased = min(most, max(-most, turn * (1 - exp(-seconds / 0.5))))
        return (heading + eased + 360).truncatingRemainder(dividingBy: 360)
    }
}
