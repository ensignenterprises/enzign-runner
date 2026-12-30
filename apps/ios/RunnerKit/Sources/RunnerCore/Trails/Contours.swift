import Foundation

/// Lines of the same height, worked out on the phone from elevation tiles.
struct Contours {
    /// Meters above the sea in one elevation tile, row by row from the north.
    struct Ground {
        static let side = 256
        let heights: [Float]

        /// From the colors of a "terrarium" picture. Nil when it has another size.
        init?(rgba: [UInt8]) {
            guard rgba.count == 4 * Self.side * Self.side else { return nil }
            heights = stride(from: 0, to: rgba.count, by: 4).map {
                Float(rgba[$0]) * 256 + Float(rgba[$0 + 1]) + Float(rgba[$0 + 2]) / 256 - 32768
            }
        }

        init(_ height: (_ column: Int, _ row: Int) -> Float) {
            heights = (0..<Self.side * Self.side).map { height($0 % Self.side, $0 / Self.side) }
        }
    }

    /// Meters from one line to the next.
    let step: Double
    /// What a line's height is written in, in meters.
    let unit: Double
    /// Every fifth line is a bold one with its height on it.
    private static let bold = 5

    /// 40 feet or 10 meters, as on most hiking maps, or a multiple of that.
    init(_ units: RunFormat.Units, times: Int = 1) {
        let (step, unit) = units == .miles ? (40 * 0.3048, 0.3048) : (10, 1)
        (self.step, self.unit) = (step * Double(times), unit)
    }

    /// GeoJSON, with `height` as a label and `bold` on each line. Tiles must
    /// all have the same zoom.
    func geoJSON(_ tiles: [MapTile: Ground]) throws -> Data {
        var out = Data(#"{"type":"FeatureCollection","features":["#.utf8), isFirst = true
        for (tile, ground) in tiles.sorted(by: { $0.key.number < $1.key.number }) {
            try Task.checkCancellation()
            let grid = Grid(tile, ground, tiles)
            for (level, lines) in grid.lines(every: step) {
                let text = lines.map { line in
                    "[" + line.map { point in
                        let place = tile.place(point)
                        return "[\(Self.short(place.longitude)),\(Self.short(place.latitude))]"
                    }.joined(separator: ",") + "]"
                }.joined(separator: ",")
                let height = Int((Double(level) * step / unit).rounded())
                out.append(contentsOf: (isFirst ? "" : ",").utf8)
                out.append(contentsOf: #"{"type":"Feature","properties":{"height":\#(height),"bold":\#(level % Self.bold == 0)},"#.utf8)
                out.append(contentsOf: #""geometry":{"type":"MultiLineString","coordinates":[\#(text)]}}"#.utf8)
                isFirst = false
                // Mountains take about a megabyte for ten tiles.
                guard out.count <= 60 << 20 else { throw TileArchive.Problem.tooLarge }
            }
        }
        out.append(contentsOf: "]}".utf8)
        return out
    }

    /// Five decimals, about a meter. Much faster than a number formatter.
    private static func short(_ degrees: Double) -> String {
        let whole = Int((abs(degrees) * 1e5).rounded()), rest = String(whole % 100_000)
        return "\(degrees < 0 ? "-" : "")\(whole / 100_000).\(String(repeating: "0", count: 5 - rest.count))\(rest)"
    }

    struct Point: Equatable { var x, y: Double }

    /// A tile's heights with one more row and column from its neighbors, so
    /// that lines meet at the edge.
    private struct Grid {
        let width: Int
        let depth: Int
        private let heights: [Float]

        init(_ tile: MapTile, _ ground: Ground, _ all: [MapTile: Ground]) {
            let side = Ground.side
            let right = all[MapTile(zoom: tile.zoom, x: tile.x + 1, y: tile.y)]
            let below = all[MapTile(zoom: tile.zoom, x: tile.x, y: tile.y + 1)]
            let corner = all[MapTile(zoom: tile.zoom, x: tile.x + 1, y: tile.y + 1)]
            // Without a neighbor the lines simply end there.
            width = right == nil ? side : side + 1
            depth = below == nil ? side : side + 1
            var heights: [Float] = []
            heights.reserveCapacity(width * depth)
            for row in 0..<side {
                heights += ground.heights[row * side..<(row + 1) * side]
                if let right { heights.append(right.heights[row * side]) }
            }
            if let below {
                heights += below.heights[0..<side]
                if right != nil { heights.append(corner?.heights[0] ?? below.heights[side - 1]) }
            }
            self.heights = heights
        }

        /// Steeper than any mountain, so the heights are damaged.
        private static let most = 6 * Ground.side * Ground.side

        /// Lines by their number, which times `step` is their height. None when
        /// the heights can't be real.
        func lines(every step: Double) -> [(level: Int, lines: [[Point]])] {
            // From one edge between two heights to the next one.
            var pieces: [Int: [(Int, Int)]] = [:], count = 0
            for row in 0..<depth - 1 {
                for column in 0..<width - 1 {
                    let at = row * width + column
                    let (a, b, c, d) = (heights[at], heights[at + 1], heights[at + width + 1], heights[at + width])
                    // Below the sea and holes in the data.
                    let low = min(a, b, c, d), high = max(a, b, c, d)
                    guard low > -1000, high < 9000 else { continue }
                    let first = Int((Double(low - Self.hair) / step).rounded(.up))
                    let last = Int((Double(high - Self.hair) / step).rounded(.down))
                    guard first <= last else { continue }
                    count += last - first + 1
                    guard count <= Self.most else { return [] }
                    for level in first...last {
                        let height = Self.height(level, step)
                        // Top, right, bottom and left edge of the square.
                        let edges = [2 * at, 2 * (at + 1) + 1, 2 * (at + width), 2 * at + 1]
                        let isCrossed = [(a > height) != (b > height), (b > height) != (c > height),
                                         (d > height) != (c > height), (a > height) != (d > height)]
                        let crossed = edges.indices.filter { isCrossed[$0] }.map { edges[$0] }
                        if crossed.count == 2 {
                            pieces[level, default: []].append((crossed[0], crossed[1]))
                        } else if crossed.count == 4 {
                            // A saddle: the middle decides which corners belong together.
                            let isHigh = (a + b + c + d) / 4 > height
                            let pairs = isHigh == (a > height) ? [(0, 1), (2, 3)] : [(0, 3), (1, 2)]
                            for (one, other) in pairs { pieces[level, default: []].append((edges[one], edges[other])) }
                        }
                    }
                }
            }
            return pieces.sorted { $0.key < $1.key }.map { level, pieces in
                (level, joined(pieces).map { line in
                    Self.simplified(line.map { point(on: $0, at: Self.height(level, step)) })
                })
            }
        }

        /// Lines are this much higher, so that no height is ever exactly on one.
        private static let hair: Float = 0.0007

        private static func height(_ level: Int, _ step: Double) -> Float { Float(Double(level) * step) + hair }

        private func point(on edge: Int, at height: Float) -> Point {
            let at = edge / 2, goesDown = edge % 2 == 1
            let a = heights[at], b = heights[goesDown ? at + width : at + 1]
            let share = Double(min(max((height - a) / (b - a), 0), 1)), x = Double(at % width), y = Double(at / width)
            return goesDown ? Point(x: x, y: y + share) : Point(x: x + share, y: y)
        }

        private func joined(_ pieces: [(Int, Int)]) -> [[Int]] {
            var at: [Int: [Int]] = [:]
            for (index, piece) in pieces.enumerated() {
                at[piece.0, default: []].append(index)
                at[piece.1, default: []].append(index)
            }
            var isUsed = [Bool](repeating: false, count: pieces.count), lines: [[Int]] = []
            func follow(_ start: Int, from first: Int) {
                var line = [start], edge = start, next: Int? = first
                while let index = next {
                    isUsed[index] = true
                    edge = pieces[index].0 == edge ? pieces[index].1 : pieces[index].0
                    line.append(edge)
                    next = at[edge]?.first { !isUsed[$0] }
                }
                lines.append(line)
            }
            // Open lines from their ends, then the rings that are left.
            for (index, piece) in pieces.enumerated() where !isUsed[index] {
                if at[piece.0]?.count == 1 { follow(piece.0, from: index) } else if at[piece.1]?.count == 1 { follow(piece.1, from: index) }
            }
            for (index, piece) in pieces.enumerated() where !isUsed[index] { follow(piece.0, from: index) }
            return lines
        }

        /// Fewer points, none further than a third of a square from the line.
        private static func simplified(_ line: [Point]) -> [Point] {
            guard line.count > 2 else { return line }
            var keeps = [Bool](repeating: false, count: line.count), open = [(0, line.count - 1)]
            keeps[0] = true
            keeps[line.count - 1] = true
            // A ring has no length from end to end, so cut it in half first.
            if line.first == line.last {
                keeps[line.count / 2] = true
                open = [(0, line.count / 2), (line.count / 2, line.count - 1)]
            }
            while let (from, to) = open.popLast() {
                guard to - from > 1 else { continue }
                let a = line[from], b = line[to], dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
                var furthest = 0.0, at = from
                for index in from + 1..<to {
                    let point = line[index]
                    let off = length > 0 ? abs((point.x - a.x) * dy - (point.y - a.y) * dx) / length : hypot(point.x - a.x, point.y - a.y)
                    if off > furthest { (furthest, at) = (off, index) }
                }
                guard furthest > 0.35 else { continue }
                keeps[at] = true
                open += [(from, at), (at, to)]
            }
            return zip(line, keeps).filter(\.1).map(\.0)
        }
    }
}

extension MapTile {
    /// Where a height of this tile is. Each stands for the middle of its square.
    fileprivate func place(_ point: Contours.Point) -> (latitude: Double, longitude: Double) {
        let side = Double(1 << zoom), size = Double(Contours.Ground.side)
        return Self.place(x: (Double(x) + (point.x + 0.5) / size) / side, y: (Double(y) + (point.y + 0.5) / size) / side)
    }
}
