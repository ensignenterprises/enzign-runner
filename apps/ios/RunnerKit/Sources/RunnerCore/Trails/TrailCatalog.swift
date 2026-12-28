import Foundation

/// What can be downloaded. The phone picks the region it is in by itself, so
/// nobody else learns where that is.
public struct TrailCatalog: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        /// Next to the catalog. A new version always has a new name.
        public let name: String
        public let bytes: Int
    }

    public struct Region: Codable, Equatable, Identifiable, Sendable {
        /// Such as "us/new-hampshire".
        public let id: String
        public let name: String
        /// How many trails there are.
        public let count: Int
        public let trails: File
        public let map: File
        fileprivate let outline: [String]

        /// The outline is about a kilometer off at worst.
        func contains(latitude: Double, longitude: Double) -> Bool {
            var isInside = false
            for ring in outline.map(Polyline.places) {
                for (a, b) in zip(ring, ring.dropFirst()) where (a.latitude > latitude) != (b.latitude > latitude) {
                    let share = (latitude - a.latitude) / (b.latitude - a.latitude)
                    if longitude < a.longitude + (b.longitude - a.longitude) * share { isInside.toggle() }
                }
            }
            return isInside
        }

        func middle() -> (latitude: Double, longitude: Double)? {
            let all = outline.flatMap(Polyline.places)
            guard let north = all.map(\.latitude).max(), let south = all.map(\.latitude).min(),
                  let east = all.map(\.longitude).max(), let west = all.map(\.longitude).min() else { return nil }
            return ((north + south) / 2, (east + west) / 2)
        }
    }

    /// Goes up when an older app couldn't read it anymore.
    public static let currentVersion = 1
    public let version: Int
    public let regions: [Region]

    public init(data: Data) throws {
        self = try JSONDecoder().decode(Self.self, from: data)
        guard version == Self.currentVersion else { throw CocoaError(.fileReadUnknown) }
    }

    public func region(latitude: Double, longitude: Double) -> Region? {
        regions.first { $0.contains(latitude: latitude, longitude: longitude) }
    }

    /// A ring as it is written in the file.
    public static func outline(_ ring: [(latitude: Double, longitude: Double)]) -> String {
        Polyline.packed(ring.map { RouteTrack.Place(latitude: $0.latitude, longitude: $0.longitude, distance: 0, time: 0) })
    }

    public func region(_ id: String) -> Region? { regions.first { $0.id == id } }
}
