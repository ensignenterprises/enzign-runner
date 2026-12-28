import Foundation

/// The paths and roads in one square of the map, read from its Mapbox Vector
/// Tile. Everything else in it is skipped.
struct PathTile {
    struct Way {
        /// In 4096ths of the tile, from its north-west corner. They go a little
        /// beyond the edge.
        var points: [(x: Int, y: Int)]
        /// Somewhere to walk for its own sake, and not a road.
        let isPath: Bool
        /// A bridge or a tunnel doesn't meet what it crosses.
        let isApart: Bool
        /// Only for getting across. Walking along some of them is forbidden, and
        /// the map doesn't say which.
        let isHighway: Bool
    }

    static let side = 4096
    let ways: [Way]

    /// `data` can still be packed.
    init(_ data: Data) throws {
        var tile = Reader([UInt8](Gzip.isPacked(data) ? try Gzip.unpacked(data, limit: 20 << 20) : data)[...]), ways: [Way] = []
        while let field = try tile.next() {
            guard field.number == 3, case .bytes(let layer) = field.value else { continue }
            ways += try Self.ways(in: layer)
        }
        self.ways = ways
    }

    // As in tools/trails, so that a hike drawn here is one there.
    private static let roads: Set<String> = [
        "living_street", "primary", "primary_link", "residential", "road", "secondary", "secondary_link", "service", "tertiary",
        "tertiary_link", "unclassified",
    ]
    private static let highways: Set<String> = ["trunk", "trunk_link"]
    private static let closed: Set<String> = ["no", "private", "military", "customers", "permit", "discouraged"]
    private static let sidewalks: Set<String> = ["sidewalk", "crossing", "traffic_island", "access_aisle"]

    /// In one line. A whole tile of a city has fewer.
    private static let mostPoints = 50_000

    private static func ways(in layer: ArraySlice<UInt8>) throws -> [Way] {
        var reader = Reader(layer), name = "", keys: [String] = [], values: [String] = [], features: [ArraySlice<UInt8>] = [], side = 4096
        while let field = try reader.next() {
            switch (field.number, field.value) {
            case (1, .bytes(let text)): name = String(decoding: text, as: UTF8.self)
            case (2, .bytes(let feature)): features.append(feature)
            case (3, .bytes(let text)): keys.append(String(decoding: text, as: UTF8.self))
            case (4, .bytes(let value)): values.append(try Self.text(value))
            case (5, .number(let number)): side = Int(clamping: number)
            default: break
            }
        }
        guard name == "roads" else { return [] }
        guard side == Self.side else { throw TileArchive.Problem.damaged }
        return try features.flatMap { try Self.ways(of: $0, keys, values) }
    }

    /// Only words and yes or no matter here.
    private static func text(_ value: ArraySlice<UInt8>) throws -> String {
        var reader = Reader(value)
        guard let field = try reader.next() else { return "" }
        switch field.value {
        case .bytes(let text): return String(decoding: text, as: UTF8.self)
        case .number(let number): return field.number == 7 ? (number == 0 ? "false" : "true") : String(number)
        }
    }

    private static func ways(of feature: ArraySlice<UInt8>, _ keys: [String], _ values: [String]) throws -> [Way] {
        var reader = Reader(feature), tags: [String: String] = [:], isLine = false, shape: ArraySlice<UInt8> = []
        while let field = try reader.next() {
            switch (field.number, field.value) {
            case (2, .bytes(let packed)):
                let numbers = try Reader.numbers(packed)
                for index in stride(from: 0, to: numbers.count - 1, by: 2) {
                    guard numbers[index] < keys.count, numbers[index + 1] < values.count else { throw TileArchive.Problem.damaged }
                    tags[keys[Int(numbers[index])]] = values[Int(numbers[index + 1])]
                }
            case (3, .number(let kind)): isLine = kind == 2
            case (4, .bytes(let packed)): shape = packed
            default: break
            }
        }
        let kind = tags["kind_detail"] ?? "", isPath = tags["kind"] == "path" && !sidewalks.contains(kind)
        guard isLine, isPath || roads.contains(kind) || highways.contains(kind), !closed.contains(tags["access"] ?? "") else { return [] }
        let isApart = tags["is_bridge"] == "true" || tags["is_tunnel"] == "true"
        return try lines(shape).map { Way(points: $0, isPath: isPath, isApart: isApart, isHighway: !isPath && highways.contains(kind)) }
    }

    private static func lines(_ shape: ArraySlice<UInt8>) throws -> [[(x: Int, y: Int)]] {
        let numbers = try Reader.numbers(shape)
        var lines: [[(x: Int, y: Int)]] = [], at = (x: 0, y: 0), index = 0, points = 0
        let near = -4 * side...4 * side
        func step(_ number: UInt64) -> Int { Int(truncatingIfNeeded: number >> 1) ^ -Int(truncatingIfNeeded: number & 1) }
        while index < numbers.count {
            let command = numbers[index] & 7, count = numbers[index] >> 3
            index += 1
            guard command == 1 || command == 2 else { continue }
            guard count <= (numbers.count - index) / 2 else { throw TileArchive.Problem.damaged }
            for _ in 0..<count {
                at = (at.x &+ step(numbers[index]), at.y &+ step(numbers[index + 1]))
                index += 2
                // Lines go only a little beyond their tile. The lowest number has no
                // opposite, so `abs` would crash on it.
                guard near.contains(at.x), near.contains(at.y) else { throw TileArchive.Problem.damaged }
                points += 1
                guard points <= mostPoints else { throw TileArchive.Problem.tooLarge }
                if command == 1 { lines.append([at]) } else if !lines.isEmpty { lines[lines.count - 1].append(at) }
            }
        }
        return lines.filter { $0.count > 1 }
    }

    /// Protocol Buffers, as far as a map needs them.
    private struct Reader {
        enum Value { case number(UInt64), bytes(ArraySlice<UInt8>) }

        private var rest: ArraySlice<UInt8>

        init(_ bytes: ArraySlice<UInt8>) { rest = bytes }

        /// Nil at the end.
        mutating func next() throws -> (number: UInt64, value: Value)? {
            guard !rest.isEmpty else { return nil }
            let key = try number()
            switch key & 7 {
            case 0: return (key >> 3, .number(try number()))
            case 1: return (key >> 3, .bytes(try take(8)))
            case 2: return (key >> 3, .bytes(try take(number())))
            case 5: return (key >> 3, .bytes(try take(4)))
            default: throw TileArchive.Problem.damaged
            }
        }

        static func numbers(_ packed: ArraySlice<UInt8>) throws -> [UInt64] {
            var reader = Reader(packed), numbers: [UInt64] = []
            while !reader.rest.isEmpty { numbers.append(try reader.number()) }
            return numbers
        }

        private mutating func take(_ count: UInt64) throws -> ArraySlice<UInt8> {
            guard count <= rest.count else { throw TileArchive.Problem.damaged }
            defer { rest = rest.dropFirst(Int(count)) }
            return rest.prefix(Int(count))
        }

        private mutating func number() throws -> UInt64 {
            var number: UInt64 = 0
            for shift in stride(from: UInt64(0), to: 64, by: 7) {
                guard let byte = rest.popFirst() else { throw TileArchive.Problem.damaged }
                number |= UInt64(byte & 127) << shift
                if byte < 128 { return number }
            }
            throw TileArchive.Problem.damaged
        }
    }
}
