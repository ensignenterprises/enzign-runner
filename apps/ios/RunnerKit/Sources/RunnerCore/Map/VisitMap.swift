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

    /// A place on a street, and the runs that passed there.
    public struct Spot: Hashable, Sendable {
        public let latitude: Double
        public let longitude: Double
        public let runs: [UUID]
    }

    private struct Cell: Hashable {
        var x: Int32, y: Int32

        /// A degree of longitude gets shorter away from the equator. Using one
        /// width for each whole degree of latitude keeps the squares lined up.
        init(latitude: Double, longitude: Double) {
            let perDegree = RouteTrack.Place.metersPerDegree / 15
            let squeeze = cos((latitude.rounded(.down) + 0.5) * .pi / 180)
            x = Int32((longitude * squeeze * perDegree).rounded(.down))
            y = Int32((latitude * perDegree).rounded(.down))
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

    /// The runs on the map, in the order given.
    public let ids: [UUID]
    private let tracks: [RouteTrack]
    /// The runs that crossed each square, as positions in `ids`.
    private var visits: [Cell: [Int]] = [:]

    /// Leave duplicates out first, or one run counts as two visits. When its
    /// task is cancelled it stops early, and then the map isn't complete.
    public init(_ runs: [(id: UUID, track: RouteTrack)]) {
        ids = runs.map(\.id)
        tracks = runs.map(\.track)
        for (index, track) in tracks.enumerated() where !Task.isCancelled {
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

    /// The closest street to a point on the map, for a finger that covers
    /// `reach` meters. `lines` are the ones drawn. Nil when none is that close.
    public func spot(
        nearLatitude latitude: Double, longitude: Double, within reach: Double, on lines: [Line]
    ) -> Spot? {
        guard let streets = RouteTrack(lines: lines.map(\.places)),
              let (place, away) = streets.nearest(latitude: latitude, longitude: longitude), away <= reach else { return nil }
        let runs = runs(nearLatitude: place.latitude, longitude: place.longitude)
        return runs.isEmpty ? nil : Spot(latitude: place.latitude, longitude: place.longitude, runs: runs)
    }

    /// The part of the lines to show first: around the first run given. One
    /// run abroad would otherwise shrink every street to a dot.
    public func opening(of lines: [Line]) -> [RouteTrack.Place] {
        guard let center = tracks.first?.lines.first?.first else { return [] }
        return lines.flatMap(\.places).filter {
            center.meters(toLatitude: $0.latitude, longitude: $0.longitude) < 20_000
        }
    }

    /// Lines to draw. A street is drawn once, by the first run that took it.
    /// Some are missing when the task is cancelled.
    public func lines() -> [Line] {
        var lines: [Line] = [], levels: [Cell: Level] = [:]
        // One place on the lines so far for each square they cross, and every
        // square close enough to be the same street.
        var drawn: [Cell: RouteTrack.Place] = [:], covered: Set<Cell> = []
        func nearestDrawn(to place: RouteTrack.Place) -> [RouteTrack.Place] {
            func away(_ other: RouteTrack.Place) -> Double {
                place.meters(toLatitude: other.latitude, longitude: other.longitude)
            }
            return Cell(latitude: place.latitude, longitude: place.longitude).block
                .compactMap { drawn[$0] }.min { away($0) < away($1) }.map { [$0] } ?? []
        }
        for track in tracks where !Task.isCancelled {
            var own: [Cell: RouteTrack.Place] = [:]
            for line in track.lines {
                var open: Line?, passing: RouteTrack.Place?
                func close() {
                    if let done = open, done.places.count > 1 {
                        lines.append(Line(level: done.level, places: RouteTrack.simplified(done.places)))
                    }
                    open = nil
                }
                for place in Self.even(line) {
                    let cell = Cell(latitude: place.latitude, longitude: place.longitude)
                    guard !covered.contains(cell) else {
                        // End on the line that is already there.
                        if open != nil { open?.places += [place] + nearestDrawn(to: place) }
                        close()
                        passing = place
                        continue
                    }
                    let level = levels[cell] ?? Level(visits: passed(cell).count)
                    levels[cell] = level
                    if own[cell] == nil { own[cell] = place }
                    if open?.level != level {
                        open?.places.append(place)
                        close()
                        // Start from the line it leaves.
                        open = Line(level: level, places: passing.map(nearestDrawn) ?? [])
                        passing = nil
                    }
                    open?.places.append(place)
                }
                close()
            }
            drawn.merge(own) { first, _ in first }
            for cell in own.keys { covered.formUnion(cell.block) }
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
