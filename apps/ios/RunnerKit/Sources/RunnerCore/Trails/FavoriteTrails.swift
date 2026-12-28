import Foundation

/// The trails someone likes. Each is kept whole, so it stays when its region is
/// removed from the phone.
public struct FavoriteTrails: Codable, Equatable, Sendable {
    public struct Favorite: Codable, Equatable, Sendable {
        public fileprivate(set) var trail: Trail
        /// Such as "us/new-hampshire".
        public let region: String
    }

    /// The newest first.
    public private(set) var all: [Favorite] = []

    public init() {}

    public func contains(_ id: String) -> Bool { all.contains { $0.trail.id == id } }

    public func region(of id: String) -> String? { all.first { $0.trail.id == id }?.region }

    /// Adds a trail, or takes it out when it is there.
    public mutating func toggle(_ trail: Trail, region: String) {
        if contains(trail.id) {
            all.removeAll { $0.trail.id == trail.id }
        } else {
            all.insert(Favorite(trail: trail, region: region), at: 0)
        }
    }

    /// Takes over what a newer list says about them.
    public mutating func update(from list: TrailList) {
        let ids = Set(all.map(\.trail.id)), newer = list.trails.filter { ids.contains($0.id) }
        for trail in newer {
            for index in all.indices where all[index].trail.id == trail.id { all[index].trail = trail }
        }
    }
}

/// Where the favorites are kept.
public struct FavoriteTrailsFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// Throws when the file is there but can't be read right now. Don't save
    /// then, because that would replace favorites nobody has seen.
    public func load() throws -> FavoriteTrails { try file.load(orNew: FavoriteTrails()) }

    public func save(_ favorites: FavoriteTrails) throws { try file.write(favorites) }

    private var file: SavedFile<FavoriteTrails> { SavedFile(url: url) }
}
