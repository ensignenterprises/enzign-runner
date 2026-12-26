/// Where a route or hill is, for the small map on its page. It holds real
/// coordinates and must never be shared.
public struct PlaceWay: Equatable, Sendable {
    /// The run it was taken from. Without the ends when those are hidden.
    public private(set) var whole: [[RouteTrack.Place]] = []
    /// The route or the hill itself. Empty when all of it is hidden.
    public private(set) var part: [[RouteTrack.Place]] = []
    /// Nil when starts are hidden.
    public private(set) var start: RouteTrack.Place?

    /// Nothing to show.
    public init() {}

    init(whole: [[RouteTrack.Place]], part: [[RouteTrack.Place]], start: RouteTrack.Place?) {
        (self.whole, self.part, self.start) = (whole, part, start)
    }
}

extension RunIndex {
    /// The way of one attempt, with the ends of every run left out when starts
    /// are hidden.
    public nonisolated func way(of attempt: Attempt, by run: HealthRun, isHill: Bool, hidingEnds: Bool) async -> PlaceWay {
        let track = await routes(of: [run], hidingEnds: hidingEnds).first?.track
        let whole = (track?.lines ?? []).map { RouteTrack.simplified($0) }
        let part = isHill ? (track?.part(from: attempt.start, to: attempt.end) ?? []).map { RouteTrack.simplified($0) } : whole
        return PlaceWay(whole: whole, part: part, start: hidingEnds ? nil : part.first?.first)
    }
}
