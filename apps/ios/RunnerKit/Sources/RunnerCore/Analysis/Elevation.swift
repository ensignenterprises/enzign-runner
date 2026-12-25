/// Height and slope at even steps along a run.
struct Elevation: Sendable {
    static let step = 10.0

    /// Smoothed heights; index 0 is the start and the last one is the finish.
    let heights: [Double]
    let positions: [Double]
    /// Slope of each step between two positions.
    let grades: [Double]

    /// `heightAt` gives the recorded height at a distance from the start.
    init?(totalDistance: Double, heightAt: (Double) -> Double) {
        guard totalDistance >= Self.step * 2 else { return nil }
        let count = Int((totalDistance / Self.step).rounded(.down))
        var positions = (0...count).map { Double($0) * Self.step }
        // Stretch the last step to the finish instead of adding a tiny one.
        positions[count] = totalDistance
        self.positions = positions

        // Two passes over about 50 m each remove sensor noise and keep hills.
        let raw = positions.map(heightAt)
        let smooth = Self.average(Self.average(raw, reach: 2), reach: 2)
        heights = smooth

        grades = (0..<count).map { index in
            let from = max(0, index - 2), to = min(count, index + 3)
            return (smooth[to] - smooth[from]) / (positions[to] - positions[from])
        }
    }

    func height(at distance: Double) -> Double {
        let index = min(max(Int(distance / Self.step), 0), heights.count - 2)
        let width = positions[index + 1] - positions[index]
        let share = min(max((distance - positions[index]) / width, 0), 1)
        return heights[index] + (heights[index + 1] - heights[index]) * share
    }

    /// Meters climbed and descended. Changes under 2 m count as noise.
    func climb(from start: Double, to end: Double) -> (gain: Double, loss: Double) {
        var inside = [height(at: start)]
        for (position, height) in zip(positions, heights) where position > start && position < end {
            inside.append(height)
        }
        inside.append(height(at: end))
        return Self.climb(inside, noise: 2)
    }

    /// The flat distance that takes the same effort.
    func flatDistance(from start: Double, to end: Double, cost: MovingCost) -> Double {
        var total = 0.0
        for (index, grade) in grades.enumerated() {
            let overlap = min(end, positions[index + 1]) - max(start, positions[index])
            if overlap > 0 { total += overlap * cost.comparedToFlat(grade: grade) }
        }
        return total
    }

    static func climb(_ heights: [Double], noise: Double) -> (gain: Double, loss: Double) {
        guard let first = heights.first else { return (0, 0) }
        var gain = 0.0, loss = 0.0
        // The turning point behind us and the furthest height since.
        var low = first, high = first
        var rising: Bool?
        for height in heights {
            switch rising {
            case nil:
                low = min(low, height)
                high = max(high, height)
                if height - low >= noise {
                    rising = true
                    high = height
                } else if high - height >= noise {
                    rising = false
                    low = height
                }
            case true?:
                if height > high {
                    high = height
                } else if high - height >= noise {
                    gain += high - low
                    rising = false
                    low = height
                }
            case false?:
                if height < low {
                    low = height
                } else if height - low >= noise {
                    loss += high - low
                    rising = true
                    high = height
                }
            }
        }
        if rising == true { gain += high - low }
        if rising == false { loss += high - low }
        return (gain, loss)
    }

    /// Averages each value with its neighbors. The reach shrinks near the ends,
    /// so the first and last heights don't move.
    private static func average(_ values: [Double], reach: Int) -> [Double] {
        values.indices.map { index in
            let near = min(reach, index, values.count - 1 - index)
            let window = values[(index - near)...(index + near)]
            return window.reduce(0, +) / Double(window.count)
        }
    }
}
