import Foundation

/// A trail from OpenStreetMap, measured by tools/trails. Its length and climb
/// come from a map, so show them as estimates.
public struct Trail: Codable, Equatable, Identifiable, Sendable {
    /// Compared by there and back, unless the trail comes back by itself.
    public enum Level: Int, Codable, CaseIterable, Comparable, Sendable {
        case easy = 1, moderate, hard

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public let id: String
    public let name: String
    /// The park around it, or else the nearest town.
    public let area: String?
    /// One way, from end to end.
    public let distance: Double
    public let isLoop: Bool
    /// Nil where the ground's height isn't known, like everything below.
    public let climb: Double?
    public let descent: Double?
    public let level: Level?
    /// Meters above the sea, evenly spaced from end to end.
    public let heights: [Double]
    /// Someone added what to know before going there.
    public let notes: String?
    private let line: String
    private let sides: [String]?

    private enum CodingKeys: String, CodingKey {
        case id, name, area = "where", distance = "meters", isLoop = "loop", climb = "up", descent = "down", level
        case heights, notes, line, sides
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        area = try values.decodeIfPresent(String.self, forKey: .area)
        distance = try values.decode(Double.self, forKey: .distance)
        isLoop = try values.decode(Bool.self, forKey: .isLoop)
        climb = try values.decodeIfPresent(Double.self, forKey: .climb)
        descent = try values.decodeIfPresent(Double.self, forKey: .descent)
        level = try values.decodeIfPresent(Int.self, forKey: .level).flatMap(Level.init)
        heights = try values.decodeIfPresent([Double].self, forKey: .heights) ?? []
        notes = try values.decodeIfPresent(String.self, forKey: .notes)
        line = try values.decode(String.self, forKey: .line)
        sides = try values.decodeIfPresent([String].self, forKey: .sides)
    }

    public init(
        id: String, name: String, area: String?, isLoop: Bool, climb: Double? = nil, descent: Double? = nil,
        level: Level? = nil, heights: [Double] = [], notes: String? = nil, distance: Double? = nil, line: [RouteTrack.Place]
    ) {
        (self.id, self.name, self.area, self.isLoop, self.notes) = (id, name, area, isLoop, notes)
        (self.climb, self.descent, self.level, self.heights) = (climb, descent, level, heights)
        self.line = Polyline.packed(line)
        sides = nil
        self.distance = distance ?? Polyline.places(self.line).last?.distance ?? 0
    }

    /// The same trail with another name and other notes, and a new area if any.
    public func renamed(_ name: String, notes: String?, area new: String? = nil) -> Trail {
        Trail(
            id: id, name: name, area: new ?? area, isLoop: isLoop, climb: climb, descent: descent, level: level, heights: heights, notes: notes,
            distance: distance, line: places
        )
    }

    /// Meters. No trail is longer, not even one across a continent, so the file
    /// must be damaged.
    static let longest = 6_000_000.0
    /// Meters. How far from its trail a side path may begin. Together they can
    /// be as long as the trail.
    private static let farthestAside = 100_000.0

    /// Has a line on the map and numbers that a trail can have. Files from the
    /// web can be damaged, and an endless trail can't even be written as text.
    var isSound: Bool {
        // Before anything is unpacked: two letters can be a place of 32 bytes.
        // The Continental Divide Trail through Colorado has 68,000 letters.
        guard line.utf8.count + (sides ?? []).reduce(0, { $0 + $1.utf8.count + 1 }) <= 1_000_000 else { return false }
        let heights = heights + [climb, descent].compactMap { $0 }, line = places, others = sidePlaces
        // Drawn with fewer points than it was measured with, but not another
        // trail. That also keeps its map from covering half the world.
        let drawn = line.last?.distance ?? 0, extra = others.reduce(0) { $0 + ($1.last?.distance ?? 0) }
        return line.count > 1
            && (1...Self.longest).contains(distance) && abs(drawn - distance) < 100 + distance / 4 && extra <= max(Self.farthestAside, distance)
            && others.allSatisfy { side in side.first.map { TrailList.meters(from: ($0.latitude, $0.longitude), to: line) <= Self.farthestAside } ?? true }
            && heights.count < 10_000 && heights.allSatisfy { (-1000...100_000).contains($0) } && [climb, descent].allSatisfy { $0 ?? 0 >= 0 }
            && !id.isEmpty && !name.isEmpty
    }

    /// From end to end, starting at the lower one. Distances are along the line.
    public var places: [RouteTrack.Place] { Polyline.places(line) }

    /// Short ways off it, such as to a view.
    public var sidePlaces: [[RouteTrack.Place]] { (sides ?? []).map(Polyline.places) }

    /// Meters from a place to the closest part of it.
    public func away(fromLatitude latitude: Double, longitude: Double) -> Double {
        TrailList.meters(from: (latitude, longitude), to: places)
    }

    /// Its shape for a list, without a map.
    public var outline: RouteShape? { RouteShape.whole([places]) }

    /// Seconds to walk it once, by Naismith's rule: 5 km an hour, and an hour
    /// more for every 600 m of climb. Rests are not in it.
    public var walkingTime: Double { distance / 5000 * 3600 + (climb ?? 0) / 600 * 3600 }
}

/// Google's text format for lines, with places about a meter apart at best.
enum Polyline {
    static func places(_ text: String) -> [RouteTrack.Place] {
        var places: [RouteTrack.Place] = [], values = (0, 0), isLongitude = false
        var bits = 0, shift = 0
        for byte in text.utf8 {
            guard byte >= 63, shift < 40 else { return places }
            bits |= (Int(byte - 63) & 31) << shift
            shift += 5
            guard byte - 63 < 32 else { continue }
            let change = bits & 1 == 1 ? ~(bits >> 1) : bits >> 1
            (bits, shift) = (0, 0)
            if !isLongitude {
                values.0 += change
            } else {
                values.1 += change
                var place = RouteTrack.Place(
                    latitude: Double(values.0) / 1e5, longitude: Double(values.1) / 1e5, distance: 0, time: 0
                )
                // Nothing that isn't on Earth.
                guard abs(place.latitude) <= 90, abs(place.longitude) <= 180 else { return places }
                if let last = places.last {
                    place.distance = last.distance + last.meters(toLatitude: place.latitude, longitude: place.longitude)
                }
                places.append(place)
            }
            isLongitude.toggle()
        }
        return places
    }

    static func packed(_ line: [RouteTrack.Place]) -> String {
        var bytes: [UInt8] = [], last = (0, 0)
        for place in line {
            let now = (Int((place.latitude * 1e5).rounded()), Int((place.longitude * 1e5).rounded()))
            add(now.0 - last.0, to: &bytes)
            add(now.1 - last.1, to: &bytes)
            last = now
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Whole numbers in the same format, each as the change from the one before.
    static func packed(_ numbers: [Int]) -> String {
        var bytes: [UInt8] = [], last = 0
        for number in numbers {
            add(number - last, to: &bytes)
            last = number
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Empty when the text is damaged.
    static func numbers(_ text: String) -> [Int] {
        var numbers: [Int] = [], last = 0, bits = 0, shift = 0
        for byte in text.utf8 {
            guard (63..<127).contains(byte), shift < 40 else { return [] }
            bits |= (Int(byte - 63) & 31) << shift
            shift += 5
            guard byte - 63 < 32 else { continue }
            last += bits & 1 == 1 ? ~(bits >> 1) : bits >> 1
            // Far more than any height or time, and too little to overflow.
            guard abs(last) < 1 << 40 else { return [] }
            numbers.append(last)
            (bits, shift) = (0, 0)
        }
        return shift == 0 ? numbers : []
    }

    private static func add(_ change: Int, to bytes: inout [UInt8]) {
        var bits = change < 0 ? ~(change << 1) : change << 1
        while bits >= 32 {
            bytes.append(UInt8(32 | bits & 31) + 63)
            bits >>= 5
        }
        bytes.append(UInt8(bits) + 63)
    }
}
