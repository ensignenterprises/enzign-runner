/// Height and slope at even steps along a run.
struct Elevation: Sendable {
    static let step = 10.0

    /// A barometer feels small changes well, but wind moves it by a meter or so.
    static let barometerNoise = 2.0

    /// How far GPS height wanders on flat ground, which goes on for minutes and
    /// so can't be averaged out. `accuracy` is what the device says, in meters.
    static func gpsNoise(accuracy: Double) -> Double { max(10, 3 * accuracy) }

    /// Smoothed heights; index 0 is the start and the last one is the finish.
    /// Changes in height during a pause are left out.
    let heights: [Double]
    let positions: [Double]
    /// Slope of each step between two positions.
    let grades: [Double]
    /// Stretches with no altitude readings, filled in with a straight line.
    private let gaps: [Span]
    /// Rises and falls smaller than this may not be real.
    let noise: Double
    /// Meters the height changed during all pauses so far, from a distance on.
    private let lifts: [(at: Double, meters: Double)]
    private let gain: Curve
    private let loss: Curve

    /// `heightAt` gives the recorded height at a distance from the start,
    /// without the `lifts`.
    init?(
        totalDistance: Double, noise: Double, gaps: [Span] = [], lifts: [(at: Double, meters: Double)] = [],
        heightAt: (Double) -> Double
    ) {
        guard totalDistance >= Self.step * 2 else { return nil }
        let count = Int((totalDistance / Self.step).rounded(.down))
        var positions = (0...count).map { Double($0) * Self.step }
        // Stretch the last step to the finish instead of adding a tiny one.
        positions[count] = totalDistance
        self.positions = positions
        self.gaps = gaps
        self.noise = noise
        self.lifts = lifts

        // Two passes over about 50 m each remove sensor noise and keep hills.
        let raw = positions.map(heightAt)
        let smooth = Self.average(Self.average(raw, reach: 2), reach: 2)
        heights = smooth
        (gain, loss) = Self.climbs(smooth, at: positions, noise: noise)

        grades = (0..<count).map { index in
            let from = max(0, index - 2), to = min(count, index + 3)
            return (smooth[to] - smooth[from]) / (positions[to] - positions[from])
        }
    }

    /// The highest point. Leaves out the first and last 40 m, where there is too
    /// little to smooth: one bad reading while GPS settles would be the highest.
    var highest: Double? { zip(positions, heights).dropFirst(4).dropLast(4).map { $1 + lift(at: $0) }.max() }

    /// Meters above the sea.
    func altitude(at distance: Double) -> Double { height(at: distance) + lift(at: distance) }

    private func lift(at distance: Double) -> Double { lifts.last { $0.at < distance }?.meters ?? 0 }

    func isMeasured(at distance: Double) -> Bool {
        !gaps.contains { $0.start < distance && distance < $0.end }
    }

    /// Only for comparing two places on the run. See `altitude`.
    func height(at distance: Double) -> Double {
        let index = min(max(Int(distance / Self.step), 0), heights.count - 2)
        let width = positions[index + 1] - positions[index]
        let share = min(max((distance - positions[index]) / width, 0), 1)
        return heights[index] + (heights[index + 1] - heights[index]) * share
    }

    /// Meters climbed and descended. The parts of a run add up to its total.
    func climb(from start: Double, to end: Double) -> (gain: Double, loss: Double) {
        (gain.value(at: end) - gain.value(at: start), loss.value(at: end) - loss.value(at: start))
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

    /// Where the run turned from climbing to descending or back. Changes
    /// smaller than `noise` don't count.
    static func turns(in heights: [Double], noise: Double) -> [Int] {
        var turns: [Int] = []
        var low = 0, high = 0
        var rising: Bool?
        for (index, height) in heights.enumerated() {
            if rising != true, height < heights[low] { low = index }
            if rising != false, height > heights[high] { high = index }
            if rising != true, height - heights[low] >= noise {
                turns.append(low)
                rising = true
                high = index
            } else if rising != false, heights[high] - height >= noise {
                turns.append(high)
                rising = false
                low = index
            }
        }
        if let rising { turns.append(rising ? high : low) }
        return turns
    }

    /// Meters climbed and descended by each position.
    static func climbs(_ heights: [Double], at positions: [Double], noise: Double) -> (gain: Curve, loss: Curve) {
        var up = [Double](repeating: 0, count: heights.count), down = up
        let turns = turns(in: heights, noise: noise)
        for (from, to) in zip(turns, turns.dropFirst()) {
            var reached = heights[from]
            for index in (from + 1)...to {
                if heights[to] > heights[from] {
                    up[index] = max(0, heights[index] - reached)
                    reached = max(reached, heights[index])
                } else {
                    down[index] = max(0, reached - heights[index])
                    reached = min(reached, heights[index])
                }
            }
        }
        var gain = Curve(), loss = Curve(), climbed = 0.0, dropped = 0.0
        for index in heights.indices {
            climbed += up[index]
            dropped += down[index]
            gain.append(positions[index], climbed)
            loss.append(positions[index], dropped)
        }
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
