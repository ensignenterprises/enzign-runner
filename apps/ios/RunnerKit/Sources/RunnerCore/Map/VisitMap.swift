import Foundation

/// Everywhere the owner has been, and how often. Streets are told apart in
/// squares of about 15 m, and each run counts once however often it passed.
/// Like `RouteTrack`, it shows where someone lives and must never be shared.
public struct VisitMap: Sendable {
    public enum Level: Int, CaseIterable, Sendable {
        case once, few, often, always

        init(visits: Int) {
            self = visits < 2 ? .once : visits < 4 ? .few : visits < 10 ? .often : .always
        }

        /// The fewest visits it stands for.
        public var least: Int { [1, 2, 4, 10][rawValue] }
    }

    public struct Line: Equatable, Sendable {
        public var level: Level
        public var places: [RouteTrack.Place]
    }

    private struct Cell: Hashable {
        var x: Int32, y: Int32

        /// Web Mercator squares, which fit together everywhere on Earth.
        init(latitude: Double, longitude: Double) {
            let count = Double(1 << 21)
            let sine = sin(min(max(latitude, -85), 85) * .pi / 180)
            x = Int32(((longitude + 180) / 360 * count).rounded(.down))
            y = Int32(((0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi)) * count).rounded(.down))
        }

        private init(x: Int32, y: Int32) {
            self.x = x
            self.y = y
        }

        /// This square and the eight around it. GPS can put the same street
        /// one square over.
        var block: [Cell] {
            (-1...1).flatMap { dx in (-1...1).map { dy in Cell(x: x &+ Int32(dx), y: y &+ Int32(dy)) } }
        }
    }

    private let ids: [UUID]
    private let tracks: [RouteTrack]
    /// The runs that crossed each square, as positions in `ids`.
    private var visits: [Cell: [Int]] = [:]

    public init(_ runs: [(id: UUID, track: RouteTrack)]) {
        ids = runs.map(\.id)
        tracks = runs.map(\.track)
        for (index, track) in tracks.enumerated() {
            for line in track.lines {
                for place in Self.even(line) {
                    let cell = Cell(latitude: place.latitude, longitude: place.longitude)
                    if visits[cell]?.last != index { visits[cell, default: []].append(index) }
                }
            }
        }
    }

    /// The runs that passed a place, in the order given.
    public func runs(nearLatitude latitude: Double, longitude: Double) -> [UUID] {
        passed(Cell(latitude: latitude, longitude: longitude)).sorted().map { ids[$0] }
    }

    /// Lines to draw. A street is drawn once, by the first run that took it.
    public func lines() -> [Line] {
        var lines: [Line] = [], drawn: Set<Cell> = [], levels: [Cell: Level] = [:]
        for track in tracks {
            var own: Set<Cell> = []
            for line in track.lines {
                var open: Line?
                func close() {
                    if let done = open, done.places.count > 1 {
                        lines.append(Line(level: done.level, places: RouteTrack.simplified(done.places)))
                    }
                    open = nil
                }
                for place in Self.even(line) {
                    let cell = Cell(latitude: place.latitude, longitude: place.longitude)
                    guard !drawn.contains(cell) else {
                        // Reach the line that is already there.
                        open?.places.append(place)
                        close()
                        continue
                    }
                    let level = levels[cell] ?? Level(visits: passed(cell).count)
                    levels[cell] = level
                    own.formUnion(cell.block)
                    if open?.level != level {
                        open?.places.append(place)
                        close()
                        open = Line(level: level, places: [])
                    }
                    open?.places.append(place)
                }
                close()
            }
            drawn.formUnion(own)
        }
        return lines
    }

    private func passed(_ cell: Cell) -> Set<Int> {
        cell.block.reduce(into: []) { found, near in found.formUnion(visits[near] ?? []) }
    }

    /// The line with a place at least every 5 m, so it can't jump a square.
    private static func even(_ line: [RouteTrack.Place]) -> [RouteTrack.Place] {
        guard let first = line.first else { return [] }
        return zip(line, line.dropFirst()).reduce(into: [first]) { places, step in
            let (a, b) = step
            let count = max(1, Int((a.meters(toLatitude: b.latitude, longitude: b.longitude) / 5).rounded(.up)))
            for index in 1...count { places.append(a.moved(Double(index) / Double(count), towards: b)) }
        }
    }
}
