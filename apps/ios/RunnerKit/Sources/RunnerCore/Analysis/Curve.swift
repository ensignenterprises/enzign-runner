/// A line through points whose x never decreases. Outside its range it keeps
/// the first or last value.
struct Curve: Sendable {
    private(set) var x: [Double] = []
    private(set) var y: [Double] = []

    var isEmpty: Bool { x.isEmpty }
    var last: Double { y.last ?? 0 }

    /// Ignores a point that goes back in x.
    mutating func append(_ newX: Double, _ newY: Double) {
        if let end = x.last, newX < end { return }
        x.append(newX)
        y.append(newY)
    }

    func value(at target: Double) -> Double {
        Self.interpolate(target, from: x, to: y)
    }

    /// The first x where a rising curve reaches `target`.
    func position(of target: Double) -> Double {
        Self.interpolate(target, from: y, to: x)
    }

    /// The average height between two x values.
    func mean(from start: Double, to end: Double) -> Double {
        guard end > start else { return value(at: start) }
        var area = 0.0
        var previous = (x: start, y: value(at: start))
        var index = Self.firstIndex(in: x, notBelow: start)
        while index < x.count, x[index] < end {
            area += (x[index] - previous.x) * (y[index] + previous.y) / 2
            previous = (x[index], y[index])
            index += 1
        }
        area += (end - previous.x) * (value(at: end) + previous.y) / 2
        return area / (end - start)
    }

    /// The values recorded between two x values.
    func values(from start: Double, to end: Double) -> ArraySlice<Double> {
        var index = Self.firstIndex(in: x, notBelow: start)
        let first = index
        while index < x.count, x[index] <= end { index += 1 }
        return y[first..<index]
    }

    func scaled(by factor: Double) -> Curve {
        var copy = self
        copy.y = y.map { $0 * factor }
        return copy
    }

    /// A running total of amounts, each spread evenly over its span.
    static func runningTotal(of amounts: [Measured], until end: Double) -> Curve {
        var changes: [(at: Double, rate: Double)] = []
        for item in amounts where item.amount > 0 && item.span.start < end {
            let stop = min(max(item.span.end, 0), end)
            // An instant reading counts over the second before it.
            let start = max(0, min(max(item.span.start, 0), stop - 1))
            guard stop > start else { continue }
            let rate = item.amount / (stop - start)
            changes.append((start, rate))
            changes.append((stop, -rate))
        }
        changes.sort { $0.at < $1.at }

        var curve = Curve()
        curve.append(0, 0)
        var rate = 0.0, total = 0.0, time = 0.0
        for change in changes {
            if change.at > time {
                total += max(0, rate) * (change.at - time)
                time = change.at
                curve.append(time, total)
            }
            rate += change.rate
        }
        curve.append(end, total)
        return curve
    }

    private static func firstIndex(in values: [Double], notBelow target: Double) -> Int {
        var low = 0, high = values.count
        while low < high {
            let middle = (low + high) / 2
            if values[middle] < target { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private static func interpolate(_ target: Double, from: [Double], to: [Double]) -> Double {
        guard let first = to.first, let last = to.last else { return 0 }
        let index = firstIndex(in: from, notBelow: target)
        if index == 0 { return first }
        if index == from.count { return last }
        let width = from[index] - from[index - 1]
        guard width > 0 else { return to[index] }
        return to[index - 1] + (to[index] - to[index - 1]) * (target - from[index - 1]) / width
    }
}
