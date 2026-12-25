/// Plays a run back. One clock gives everything a replay shows, so the marker,
/// the charts and the numbers can't drift apart.
public struct RunReplay: Sendable {
    public struct Moment: Equatable, Sendable {
        /// Running seconds, pauses left out.
        public var time: Double
        public var distance: Double
        /// Nil in a GPS gap.
        public var place: RouteTrack.Place?
        /// Degrees clockwise from north, steady enough to point a camera with.
        public var heading: Double?
        /// The chart readings here.
        public var reading: ChartPoint
    }

    public let duration: Double
    private let track: RouteTrack
    private let distance: Curve
    private let points: [ChartPoint]

    /// Nil when it isn't known where the runner was at each moment.
    public init?(_ track: RouteTrack, _ run: RunAnalysis) {
        guard !run.points.isEmpty, run.total.time > 0 else { return nil }
        self.track = track
        duration = run.total.time
        distance = run.tracks.distance
        points = run.points
    }

    public func moment(at time: Double) -> Moment {
        let time = min(max(time, 0), duration)
        let meters = distance.value(at: time)
        let index = min(max(Int((meters / Elevation.step).rounded()), 0), points.count - 1)
        return Moment(
            time: time, distance: meters, place: track.place(at: meters),
            heading: heading(at: meters), reading: points[index]
        )
    }

    /// When the runner first reached a distance.
    public func time(at distance: Double) -> Double { self.distance.position(of: distance) }

    /// Looks 40 m back and ahead, so GPS wobble doesn't swing the camera.
    private func heading(at meters: Double) -> Double? {
        guard let here = track.place(at: meters) else { return nil }
        let back = track.place(at: max(0, meters - 40)) ?? here
        let ahead = track.place(at: min(distance.last, meters + 40)) ?? here
        return back.heading(to: ahead)
    }
}
