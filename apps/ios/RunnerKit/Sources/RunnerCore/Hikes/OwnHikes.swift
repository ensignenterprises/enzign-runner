import Foundation

/// The hikes that someone drew, or got from a friend. They stay on the phone
/// until they are sent.
public struct OwnHikes: Codable, Equatable, Sendable {
    public struct Hike: Codable, Equatable, Identifiable, Sendable {
        public fileprivate(set) var trail: Trail
        /// Such as "us/new-hampshire". Nil when no region on the phone has it.
        public fileprivate(set) var region: String?
        /// False when a friend drew it.
        public let isMine: Bool
        /// The page to send it to everyone was opened.
        public fileprivate(set) var isSent = false
        public var id: String { trail.id }
    }

    /// The newest first.
    public private(set) var all: [Hike] = []

    public init() {}

    /// Unlike any id in a list.
    public static func newID() -> String { "own/\(UUID().uuidString.lowercased())" }
    public static func isOwn(_ id: String) -> Bool { id.hasPrefix("own/") }

    public func hike(_ id: String) -> Hike? { all.first { $0.id == id } }

    /// Adds a hike, or puts the changed one in the place of the old one. What
    /// was sent before the change isn't this hike anymore.
    public mutating func keep(_ trail: Trail, region: String?, isMine: Bool) {
        let new = Hike(trail: trail, region: region, isMine: isMine)
        if let index = all.firstIndex(where: { $0.id == trail.id }) { all[index] = new } else { all.insert(new, at: 0) }
    }

    public mutating func markSent(_ id: String) {
        for index in all.indices where all[index].id == id { all[index].isSent = true }
    }

    public mutating func remove(_ id: String) { all.removeAll { $0.id == id } }

    /// Whether a list has a hike by now, for everyone. It is another copy there,
    /// with the same name in the same place.
    public static func isListed(_ trail: Trail, in list: TrailList) -> Bool {
        guard let start = trail.places.first else { return false }
        var filter = TrailFilter()
        filter.text = trail.name
        return list.search(filter, near: (start.latitude, start.longitude), limit: 20).contains { found in
            !isOwn(found.id) && TrailList.plain(found.trail.name) == TrailList.plain(trail.name) && found.away ?? .infinity < 200
        }
    }
}

/// Where they are kept. They can't be worked out again.
public struct OwnHikesFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// Throws when the file is there but can't be read right now. Don't save
    /// then, because that would replace hikes nobody has seen.
    public func load() throws -> OwnHikes { try file.load(orNew: OwnHikes()) }

    public func save(_ hikes: OwnHikes) throws { try file.write(hikes) }

    private var file: SavedFile<OwnHikes> { SavedFile(url: url) }
}
