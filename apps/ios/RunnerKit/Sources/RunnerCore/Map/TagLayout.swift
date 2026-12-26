/// Puts a label next to each dot so that no label covers another one, also when
/// the dots are in one place. Works in points on the screen.
public struct TagLayout: Sendable {
    public struct Tag: Equatable, Sendable {
        /// The middle of the dot.
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            (self.x, self.y, self.width, self.height) = (x, y, width, height)
        }
    }

    /// From the middle of a dot to the middle of its label.
    public struct Offset: Equatable, Sendable {
        public var x: Double
        public var y: Double
    }

    /// Points between a label and the middle of its dot, or another label.
    private let away: Double, space = 2.0
    /// More of them before a label moves back closer to its dot, or two labels
    /// that just fit would jump back and forth.
    private let spare = 6.0
    /// Where each label was the last time, so they don't jump around.
    private var slots: [Int] = []

    public init(away: Double = 14) { self.away = away }

    /// The first label gets the best place. Pass the same ones in the same
    /// order each time.
    public mutating func offsets(for tags: [Tag]) -> [Offset] {
        if slots.count != tags.count { slots = Array(repeating: 0, count: tags.count) }
        var taken: [Tag] = [], offsets: [Offset] = []
        for (index, tag) in tags.enumerated() {
            let choices = choices(for: tag)
            func box(_ slot: Int) -> Tag {
                Tag(x: tag.x + choices[slot].x, y: tag.y + choices[slot].y, width: tag.width, height: tag.height)
            }
            func isFree(_ slot: Int, with space: Double) -> Bool { !taken.contains { overlap($0, box(slot), space) } }
            let last = slots[index], isBeside = last < Self.beside
            let slot = isFree(last, with: space)
                ? isBeside ? last : choices.indices.prefix(last).first { isFree($0, with: space + spare) } ?? last
                : choices.indices.first { isFree($0, with: space) } ?? 0
            slots[index] = slot
            taken.append(box(slot))
            offsets.append(choices[slot])
        }
        return offsets
    }

    private func overlap(_ a: Tag, _ b: Tag, _ space: Double) -> Bool {
        abs(a.x - b.x) < (a.width + b.width) / 2 + space && abs(a.y - b.y) < (a.height + b.height) / 2 + space
    }

    /// How many of the choices are right next to the dot.
    private static let beside = 4

    /// Above, left, right and below, then further up and down.
    private func choices(for tag: Tag) -> [Offset] {
        let up = away + tag.height / 2, side = away + tag.width / 2, row = tag.height + space + 1
        var choices = [Offset(x: 0, y: -up), Offset(x: -side, y: 0), Offset(x: side, y: 0), Offset(x: 0, y: up)]
        for more in 1...8 {
            for x in [0, -side, side] {
                choices += [Offset(x: x, y: -up - Double(more) * row), Offset(x: x, y: up + Double(more) * row)]
            }
        }
        return choices
    }
}
