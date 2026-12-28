import Foundation

/// The trail that a recording goes along, and whether its offline map covers
/// the place. Someone can start from a trail, or hike onto one they saved.
public struct TrailChoice: Equatable, Sendable {
    public private(set) var trail: Trail?
    /// Nil when its map isn't on the phone.
    public private(set) var saved: SavedTrail?
    /// False beyond the edge of the saved map, where it would be empty.
    public private(set) var isCovered = true
    /// By the person, and not because they came past it.
    private let isChosen: Bool

    /// The map to show, or nil for the usual one.
    public var map: SavedTrail? { isCovered ? saved : nil }

    public init(_ trail: Trail? = nil, saved: SavedTrail? = nil) {
        (self.trail, self.saved) = (trail, saved)
        isChosen = trail != nil
    }

    /// Meters. Closer than this, someone is on a trail.
    private static let near = 100.0

    /// Call it now and then with the newest place. Only a hike finds a trail by
    /// itself, because a run often passes one without following it.
    public mutating func move(latitude: Double, longitude: Double, isHike: Bool, among shelf: [SavedTrail]) {
        func away(_ trail: Trail) -> Double {
            TrailList(region: "", name: "", trails: [trail]).search(near: (latitude, longitude)).first?.away ?? .infinity
        }
        if let saved {
            isCovered = away(saved.trail) <= TrailPacker.reach
            if !isChosen, !isCovered || !isHike { (trail, self.saved, isCovered) = (nil, nil, true) }
        }
        guard saved == nil, isHike || isChosen else { return }
        let found = shelf.filter { !isChosen || $0.id == trail?.id }.map { ($0, away($0.trail)) }.min { $0.1 < $1.1 }
        if let (found, distance) = found, isChosen || distance <= Self.near {
            (trail, saved, isCovered) = (found.trail, found, distance <= TrailPacker.reach)
        }
    }
}
