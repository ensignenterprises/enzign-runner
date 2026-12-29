import Foundation

/// The mapped paths of an area, joined where they meet, for finding the way
/// between two places on them.
public struct PathNetwork: Sendable {
    /// A place on a path, by its number.
    typealias Stop = Int

    private struct Edge: Sendable {
        let to: Stop
        let meters: Double
        var isHighway = false
    }

    /// In 4096ths of a tile of the deepest zoom, from the corner of the world.
    private typealias Point = (x: Double, y: Double)

    static let zoom = 15
    private let points: [(x: Double, y: Double)]
    private let edges: [[Edge]]
    /// Where someone can begin or turn. Roads only lead from one path to another.
    private let isOnPath: [Bool]
    private let cells: [Cell: [Stop]]

    public var isEmpty: Bool { points.isEmpty }
    var count: Int { points.count }

    /// `tiles` are vector tiles of zoom 15.
    public init(_ tiles: [MapTile: Data]) throws {
        var builder = Builder()
        for (tile, data) in tiles.sorted(by: { $0.key.number < $1.key.number }) where tile.zoom == Self.zoom {
            try Task.checkCancellation()
            for way in try PathTile(data).ways { try builder.add(way, in: tile) }
        }
        try builder.join()
        let (points, edges, isOnPath) = try builder.finished()
        (self.points, self.edges, self.isOnPath) = (points, edges, isOnPath)
        cells = Dictionary(grouping: points.indices.filter { isOnPath[$0] }) { Cell(points[$0]) }
    }

    // MARK: Asking

    /// Meters in one 4096th of a tile.
    private static func unit(at y: Double) -> Double {
        40_075_017 * cos(MapTile.place(x: 0, y: y / side).latitude * .pi / 180) / side
    }

    private static let side = Double(1 << zoom) * Double(PathTile.side)

    private static func point(_ latitude: Double, _ longitude: Double) -> Point {
        let place = MapTile.position(latitude: latitude, longitude: longitude)
        return (place.x * side, place.y * side)
    }

    func place(_ stop: Stop) -> RouteTrack.Place {
        let place = MapTile.place(x: points[stop].x / Self.side, y: points[stop].y / Self.side)
        return RouteTrack.Place(latitude: place.latitude, longitude: place.longitude, distance: 0, time: 0)
    }

    /// Every place on a path within some meters, with how far away it is.
    func stops(near latitude: Double, _ longitude: Double, within meters: Double) -> [(stop: Stop, away: Double)] {
        let point = Self.point(latitude, longitude), unit = Self.unit(at: point.y), reach = meters / unit
        return Cell.around(point, reach).flatMap { cells[$0] ?? [] }.compactMap { stop in
            let away = hypot(points[stop].x - point.x, points[stop].y - point.y) * unit
            return away <= meters ? (stop, away) : nil
        }
    }

    /// The place on a path that someone points to. A junction or an end that is
    /// about as close is more likely what they mean.
    func stop(near latitude: Double, _ longitude: Double, within meters: Double) -> Stop? {
        stops(near: latitude, longitude, within: meters)
            .min { $0.away - bonus($0.stop, meters) < $1.away - bonus($1.stop, meters) }?.stop
    }

    private func bonus(_ stop: Stop, _ reach: Double) -> Double { edges[stop].count == 2 ? 0 : reach / 3 }

    /// The shortest way along paths and roads, with both ends. Nil when none
    /// leads there within `limit` meters.
    func way(from start: Stop, to end: Stop, limit: Double = .infinity) -> (stops: [Stop], meters: Double)? {
        guard let (away, came) = search(from: start, to: [end], limit: limit), let meters = away[end] else { return nil }
        return (Self.back(from: end, came), meters)
    }

    /// Meters to some places, and where each step came from.
    func search(from start: Stop, to ends: Set<Stop>, limit: Double) -> (away: [Stop: Double], came: [Stop: Stop])? {
        var away = [start: 0.0], came: [Stop: Stop] = [:], open = Heap(), left = ends
        open.add(start, 0)
        while let (stop, meters) = open.next() {
            guard meters <= away[stop] ?? .infinity else { continue }
            left.remove(stop)
            if left.isEmpty { break }
            for edge in edges[stop] where meters + edge.meters < min(away[edge.to] ?? .infinity, limit) {
                away[edge.to] = meters + edge.meters
                came[edge.to] = stop
                open.add(edge.to, meters + edge.meters)
            }
        }
        return (away, came)
    }

    static func back(from end: Stop, _ came: [Stop: Stop]) -> [Stop] {
        var stops = [end]
        while let before = came[stops[stops.count - 1]] { stops.append(before) }
        return stops.reversed()
    }

    /// The next junction or end in each direction, or a place 2 km on, with how
    /// far it is and a place on the way there that shows where it goes. Two ways
    /// can lead to the same junction.
    func nextJunctions(from start: Stop) -> [(way: [Stop], meters: Double, towards: Stop)] {
        edges[start].compactMap { first in
            var before = start, at = first.to, meters = first.meters, towards = first.to, way = [start, first.to]
            while edges[at].count == 2, meters < 2000, let next = edges[at].first(where: { $0.to != before }) {
                (before, at) = (at, next.to)
                way.append(at)
                meters += next.meters
                if meters < 100 { towards = at }
            }
            return isOnPath[at] && at != start ? (way, meters, towards) : nil
        }
    }

    /// The same way on a map that has these paths too. Nil when it hasn't.
    func moved(_ way: [Stop], to other: PathNetwork) -> [Stop]? {
        var moved: [Stop] = []
        for stop in way where isOnPath[stop] {
            let place = place(stop)
            guard let next = other.stops(near: place.latitude, place.longitude, within: 1).min(by: { $0.away < $1.away })?.stop else { return nil }
            guard let last = moved.last else {
                moved = [next]
                continue
            }
            if next == last { continue }
            // The places on a path are 30 m apart at most. Roads are in between.
            guard let on = other.way(from: last, to: next) else { return nil }
            moved += on.stops.dropFirst()
        }
        return moved.isEmpty ? nil : moved
    }

    // MARK: Parts

    private struct Cell: Hashable {
        /// About 55 m in New Hampshire.
        static let side = 256.0
        let x: Int
        let y: Int

        init(x: Int, y: Int) { (self.x, self.y) = (x, y) }
        init(_ point: Point) { self.init(x: Int((point.x / Self.side).rounded(.down)), y: Int((point.y / Self.side).rounded(.down))) }

        static func around(_ point: Point, _ reach: Double) -> [Cell] {
            between((point.x - reach, point.y - reach), (point.x + reach, point.y + reach))
        }

        /// Those that a straight line goes through.
        static func along(_ a: Point, _ b: Point) -> [Cell] {
            let (west, east) = a.x <= b.x ? (a, b) : (b, a), first = Cell(west).x, last = Cell(east).x
            func y(_ x: Double) -> Double { east.x > west.x ? west.y + (east.y - west.y) * (x - west.x) / (east.x - west.x) : east.y }
            return (first...last).flatMap { column in
                let from = column == first ? west.y : y(Double(column) * side), to = column == last ? east.y : y(Double(column + 1) * side)
                return between((Double(column) * side, from), (Double(column) * side, to))
            }
        }

        static func between(_ a: Point, _ b: Point) -> [Cell] {
            let first = Cell((min(a.x, b.x), min(a.y, b.y))), last = Cell((max(a.x, b.x), max(a.y, b.y)))
            return (first.x...last.x).flatMap { x in (first.y...last.y).map { Cell(x: x, y: $0) } }
        }
    }

    private struct Heap {
        private var items: [(stop: Stop, meters: Double)] = []

        mutating func add(_ stop: Stop, _ meters: Double) {
            items.append((stop, meters))
            var index = items.count - 1
            while index > 0, items[index].meters < items[(index - 1) / 2].meters {
                items.swapAt(index, (index - 1) / 2)
                index = (index - 1) / 2
            }
        }

        mutating func next() -> (stop: Stop, meters: Double)? {
            guard let first = items.first, let last = items.popLast() else { return nil }
            guard !items.isEmpty else { return first }
            items[0] = last
            var index = 0
            while true {
                let small = [2 * index + 1, 2 * index + 2].filter { $0 < items.count }.min { items[$0].meters < items[$1].meters }
                guard let small, items[small].meters < items[index].meters else { return first }
                items.swapAt(index, small)
                index = small
            }
        }
    }

    /// Cuts lines out of their tiles and joins them again. A tile says nothing
    /// about which lines meet, only where they are.
    private struct Builder {
        private struct Piece {
            let a: Point
            let b: Point
            let isPath: Bool
            let isApart: Bool
            let isHighway: Bool
            /// Shares of the way from `a` to `b` where something else meets it.
            var cuts: [Double] = []

            func at(_ share: Double) -> Point { (a.x + (b.x - a.x) * share, a.y + (b.y - a.y) * share) }
        }

        /// About 2.5 m. The tiles round to 20 cm and leave out small bends.
        private static let near = 12.0
        /// Meters between two stops at most.
        private static let step = 30.0
        /// Meters along a highway at most, from where one path or road meets it
        /// to the next.
        private static let across = 300.0
        /// Far more than any real area has. A damaged or hostile map must not
        /// fill the memory: in one place, every line could cross every other.
        private static let mostPieces = 400_000, mostInACell = 600, mostEntries = 3_000_000, mostLinks = 400_000, mostStops = 1_500_000

        private var pieces: [Piece] = []
        private var ends: [(at: Point, isHighway: Bool)] = []
        private var links: [(a: Point, b: Point, isHighway: Bool)] = []

        mutating func add(_ way: PathTile.Way, in tile: MapTile) throws {
            guard pieces.count + way.points.count <= Self.mostPieces else { throw TileArchive.Problem.tooLarge }
            let left = Double(tile.x * PathTile.side), top = Double(tile.y * PathTile.side)
            var last: Point?
            for (a, b) in zip(way.points, way.points.dropFirst()) {
                // Neighbors have what is beyond the edge.
                guard let (from, to) = Self.inside((Double(a.x), Double(a.y)), (Double(b.x), Double(b.y))), from != to else { continue }
                let start = (from.x + left, from.y + top), end = (to.x + left, to.y + top)
                pieces.append(Piece(a: start, b: end, isPath: way.isPath, isApart: way.isApart, isHighway: way.isHighway))
                if last.map({ $0 != start }) ?? true { ends += [last, start].compactMap { $0 }.map { ($0, way.isHighway) } }
                last = end
            }
            if let last { ends.append((last, way.isHighway)) }
        }

        /// The part of a line within the tile.
        private static func inside(_ a: Point, _ b: Point) -> (Point, Point)? {
            var low = 0.0, high = 1.0
            let side = Double(PathTile.side), dx = b.x - a.x, dy = b.y - a.y
            for (change, room) in [(-dx, a.x), (dx, side - a.x), (-dy, a.y), (dy, side - a.y)] {
                if change == 0 {
                    if room < 0 { return nil }
                } else if change < 0 {
                    low = max(low, room / change)
                } else {
                    high = min(high, room / change)
                }
            }
            guard low <= high else { return nil }
            func at(_ share: Double) -> Point { ((a.x + dx * share).rounded(), (a.y + dy * share).rounded()) }
            return (at(low), at(high))
        }

        mutating func join() throws {
            var cells: [Cell: [Int]] = [:]
            var count = 0
            for (index, piece) in pieces.enumerated() {
                if index % 1000 == 0 { try Task.checkCancellation() }
                for cell in Cell.along(piece.a, piece.b) {
                    cells[cell, default: []].append(index)
                    count += 1
                    guard count <= Self.mostEntries, cells[cell]?.count ?? 0 <= Self.mostInACell else { throw TileArchive.Problem.tooLarge }
                }
            }
            // Two paths that cross.
            for near in cells.values {
                guard links.count <= Self.mostLinks else { throw TileArchive.Problem.tooLarge }
                try Task.checkCancellation()
                for (place, i) in near.enumerated() where !pieces[i].isApart {
                    for j in near[(place + 1)...] where !pieces[j].isApart {
                        guard let (first, second) = Self.crossing(pieces[i], pieces[j]) else { continue }
                        pieces[i].cuts.append(first)
                        pieces[j].cuts.append(second)
                        links.append((pieces[i].at(first), pieces[j].at(second), pieces[i].isHighway && pieces[j].isHighway))
                    }
                }
            }
            // A path that ends at another one, or at the edge of its tile.
            for (count, (end, isHighway)) in ends.enumerated() {
                if count % 1000 == 0 { try Task.checkCancellation() }
                guard links.count <= Self.mostLinks else { throw TileArchive.Problem.tooLarge }
                for index in Set(Cell.around(end, Self.near).flatMap { cells[$0] ?? [] }) {
                    let piece = pieces[index], dx = piece.b.x - piece.a.x, dy = piece.b.y - piece.a.y
                    guard piece.a != end, piece.b != end else { continue }
                    let share = min(1, max(0, ((end.x - piece.a.x) * dx + (end.y - piece.a.y) * dy) / (dx * dx + dy * dy)))
                    let foot = piece.at(share)
                    guard hypot(foot.x - end.x, foot.y - end.y) <= Self.near else { continue }
                    pieces[index].cuts.append(share)
                    links.append((end, foot, isHighway && piece.isHighway))
                }
            }
        }

        private static func crossing(_ one: Piece, _ other: Piece) -> (Double, Double)? {
            let ax = one.b.x - one.a.x, ay = one.b.y - one.a.y, bx = other.b.x - other.a.x, by = other.b.y - other.a.y
            let turn = ax * by - ay * bx
            guard turn != 0 else { return nil }
            let dx = other.a.x - one.a.x, dy = other.a.y - one.a.y
            let first = (dx * by - dy * bx) / turn, second = (dx * ay - dy * ax) / turn
            return (0...1).contains(first) && (0...1).contains(second) ? (first, second) : nil
        }

        private struct Spot: Hashable {
            let x: Int
            let y: Int
            init(_ point: Point) { (x, y) = (Int(point.x.rounded()), Int(point.y.rounded())) }
        }

        func finished() throws -> ([Point], [[Edge]], [Bool]) {
            var numbers: [Spot: Stop] = [:], points: [Point] = [], edges: [[Edge]] = [], isOnPath: [Bool] = []
            func stop(_ point: Point, _ isPath: Bool) -> Stop {
                let number = numbers[Spot(point)] ?? points.count
                if number == points.count {
                    numbers[Spot(point)] = number
                    points.append(point)
                    edges.append([])
                    isOnPath.append(false)
                }
                if isPath { isOnPath[number] = true }
                return number
            }
            func connect(_ a: Stop, _ b: Stop, isHighway: Bool) {
                guard a != b else { return }
                if let known = edges[a].firstIndex(where: { $0.to == b }) {
                    // A path along the same line can be walked all the way.
                    guard edges[a][known].isHighway, !isHighway, let back = edges[b].firstIndex(where: { $0.to == a }) else { return }
                    (edges[a][known].isHighway, edges[b][back].isHighway) = (false, false)
                    return
                }
                let meters = hypot(points[a].x - points[b].x, points[a].y - points[b].y) * PathNetwork.unit(at: points[a].y)
                edges[a].append(Edge(to: b, meters: meters, isHighway: isHighway))
                edges[b].append(Edge(to: a, meters: meters, isHighway: isHighway))
            }
            for piece in pieces {
                guard points.count <= Self.mostStops else { throw TileArchive.Problem.tooLarge }
                let length = hypot(piece.b.x - piece.a.x, piece.b.y - piece.a.y) * PathNetwork.unit(at: piece.a.y)
                let marks = ([0, 1] + piece.cuts).sorted()
                var last = stop(piece.a, piece.isPath)
                for (from, to) in zip(marks, marks.dropFirst()) where to > from {
                    let count = max(1, Int(((to - from) * length / Self.step).rounded(.up)))
                    for index in 1...count {
                        let next = stop(piece.at(from + (to - from) * Double(index) / Double(count)), piece.isPath)
                        connect(last, next, isHighway: piece.isHighway)
                        last = next
                    }
                }
            }
            for (a, b, isHighway) in links {
                guard let a = numbers[Spot(a)], let b = numbers[Spot(b)] else { continue }
                connect(a, b, isHighway: isHighway)
            }
            return (points, Self.onlyAcross(edges), isOnPath)
        }

        /// Leaves of each highway only what leads from one path or road to
        /// another close by.
        private static func onlyAcross(_ edges: [[Edge]]) -> [[Edge]] {
            /// Meters along the highway to the closest path or road.
            var away = [Double](repeating: .infinity, count: edges.count), open = Heap()
            for stop in edges.indices where edges[stop].contains(where: { !$0.isHighway }) {
                away[stop] = 0
                open.add(stop, 0)
            }
            while let (stop, meters) = open.next() {
                guard meters <= away[stop] else { continue }
                for edge in edges[stop] where edge.isHighway && meters + edge.meters < min(away[edge.to], across) {
                    away[edge.to] = meters + edge.meters
                    open.add(edge.to, meters + edge.meters)
                }
            }
            return edges.indices.map { stop in
                edges[stop].filter { !$0.isHighway || away[stop] + $0.meters + away[$0.to] <= across }
            }
        }
    }
}
