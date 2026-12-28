/// Splits a run or hike into uphill, downhill and flat sections.
struct SectionFinder {
    /// Slopes gentler than this are flat.
    static let hillGrade = 0.02
    /// Shorter pieces join a neighbor, so small bumps don't become sections.
    let shortest: Double
    /// A hill must rise or fall at least this many meters.
    let smallestHill: Double

    /// Hikes are longer and steeper, so they get fewer, bigger sections.
    init(for activity: Activity) {
        shortest = activity == .hike ? 400 : 150
        smallestHill = activity == .hike ? 15 : 4
    }

    struct Piece: Equatable {
        var terrain: Terrain
        var start: Double
        var end: Double
        var climb: Double

        var length: Double { end - start }
        var grade: Double { length > 0 ? climb / length : 0 }
    }

    func pieces(in elevation: Elevation) -> [Piece] {
        var pieces = elevation.grades.enumerated().map { index, grade in
            Piece(
                terrain: Self.terrain(for: grade),
                start: elevation.positions[index], end: elevation.positions[index + 1],
                climb: elevation.heights[index + 1] - elevation.heights[index]
            )
        }
        pieces = Self.joined(pieces)

        while pieces.count > 1,
              let index = pieces.indices.min(by: { pieces[$0].length < pieces[$1].length }),
              pieces[index].length < shortest {
            Self.absorb(index, in: &pieces)
        }

        let lowest = max(smallestHill, elevation.noise)
        for index in pieces.indices {
            let isHill = abs(pieces[index].climb) >= lowest
            pieces[index].terrain = isHill ? Self.terrain(for: pieces[index].grade) : .flat
        }
        return Self.joined(pieces)
    }

    private static func terrain(for grade: Double) -> Terrain {
        if grade >= hillGrade { return .uphill }
        if grade <= -hillGrade { return .downhill }
        return .flat
    }

    /// Gives a short piece to the neighbor with the most similar slope.
    private static func absorb(_ index: Int, in pieces: inout [Piece]) {
        let grade = pieces[index].grade
        let neighbors = [index - 1, index + 1].filter(pieces.indices.contains)
        guard let keeper = neighbors.min(by: {
            abs(pieces[$0].grade - grade) < abs(pieces[$1].grade - grade)
        }) else { return }
        pieces[index].terrain = pieces[keeper].terrain
        pieces = joined(pieces)
    }

    private static func joined(_ pieces: [Piece]) -> [Piece] {
        var result: [Piece] = []
        for piece in pieces {
            if let last = result.last, last.terrain == piece.terrain {
                result[result.count - 1].end = piece.end
                result[result.count - 1].climb += piece.climb
            } else {
                result.append(piece)
            }
        }
        return result
    }
}
