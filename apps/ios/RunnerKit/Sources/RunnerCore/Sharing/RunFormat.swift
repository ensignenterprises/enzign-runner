import Foundation

/// Turns measurements into short text in the runner's units.
public struct RunFormat: Sendable {
    public enum Units: String, CaseIterable, Codable, Sendable {
        case miles, kilometers

        /// Meters in one mile or kilometer.
        public var length: Double { self == .miles ? 1609.344 : 1000 }
        public var symbol: String { self == .miles ? "mi" : "km" }
    }

    public var units: Units

    public init(units: Units) {
        self.units = units
    }

    public func distance(_ meters: Double) -> String {
        "\(distanceNumber(meters)) \(units.symbol)"
    }

    /// Without the unit, for tables and big figures.
    public func distanceNumber(_ meters: Double) -> String {
        decimal(meters / units.length, places: 2)
    }

    /// For what several runs add up to: tenths, and from 100 only whole miles
    /// or kilometers.
    public func totalNumber(_ meters: Double) -> String {
        let amount = meters / units.length
        return amount < 99.95 ? decimal(amount, places: 1) : grouped(amount)
    }

    public func total(_ meters: Double) -> String { "\(totalNumber(meters)) \(units.symbol)" }

    /// A weekly goal, which is always whole.
    public func goal(_ meters: Double) -> String { "\(grouped(meters / units.length)) \(units.symbol)" }

    /// The name of a record distance, such as "400 m", "5 km" or "26.2 mi".
    /// Races up to 10 km have the same name everywhere.
    public func recordDistance(_ meters: Double) -> String {
        guard meters >= 1000 else { return "\(whole(meters)) m" }
        let named: Units = meters == Units.miles.length || (units == .miles && meters > 10_000) ? .miles : .kilometers
        let amount = decimal(meters / named.length, places: 1)
        return "\(amount.hasSuffix(".0") ? String(amount.dropLast(2)) : amount) \(named.symbol)"
    }

    /// Only a race has a measured course. The time of a training run depends
    /// on how well GPS measured the distance, so a ~ marks it as an estimate.
    public func recordTime(_ effort: BestEffort, isRace: Bool) -> String {
        (isRace ? "" : "~") + duration(effort.time)
    }

    public func spokenRecordTime(_ effort: BestEffort, isRace: Bool) -> String {
        (isRace ? "" : "about ") + spokenDuration(effort.time)
    }

    /// Minutes per mile or kilometer. Nil when standing still.
    public func pace(_ metersPerSecond: Double) -> String? {
        paceNumber(metersPerSecond).map { "\($0) /\(units.symbol)" }
    }

    /// Without the unit, for tables.
    public func paceNumber(_ metersPerSecond: Double) -> String? {
        // Slower than about two hours per mile isn't a pace, even on a steep hike.
        guard metersPerSecond > 0.2 else { return nil }
        return duration(units.length / metersPerSecond)
    }

    public func duration(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds).rounded())
        let (hours, minutes, rest) = (whole / 3600, whole / 60 % 60, whole % 60)
        return hours > 0
            ? "\(hours):\(padded(minutes)):\(padded(rest))"
            : "\(minutes):\(padded(rest))"
    }

    /// For what several runs add up to, such as "45 min", "7 h 5 min" or "121 h".
    public func totalDuration(_ seconds: Double) -> String {
        let minutes = whole(max(0, seconds) / 60)
        if minutes < 60 { return "\(minutes) min" }
        return minutes < 6000 ? "\(minutes / 60) h \(minutes % 60) min" : "\(grouped(Double(minutes / 60))) h"
    }

    /// In words, such as "1 hour 2 minutes 5 seconds".
    public func spokenDuration(_ seconds: Double) -> String {
        let whole = Int(max(0, seconds).rounded())
        let parts = [(whole / 3600, "hour"), (whole / 60 % 60, "minute"), (whole % 60, "second")]
            .filter { $0.0 > 0 }
            .map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return parts.isEmpty ? "0 seconds" : parts.joined(separator: " ")
    }

    public func spokenDistance(_ meters: Double) -> String { "\(distanceNumber(meters)) \(units.rawValue)" }

    /// Feet with miles, meters with kilometers.
    public func height(_ meters: Double) -> String {
        units == .miles ? "\(grouped(meters / 0.3048)) ft" : "\(grouped(meters)) m"
    }

    // Trails are measured on a map, so all of this is marked as an estimate.

    public func trailDistance(_ meters: Double) -> String { "~\(total(meters))" }

    /// To the nearest 10 feet or 5 meters. More would only look exact.
    public func trailClimb(_ meters: Double) -> String { "~\(height(roundedClimb(meters)))" }

    /// To the nearest 5 minutes, such as "~3:20".
    public func trailTime(_ seconds: Double) -> String {
        let minutes = max(5, 5 * whole(seconds / 300))
        return "~\(minutes / 60):\(padded(minutes % 60))"
    }

    /// Everything about a trail in words.
    public func spokenTrail(_ trail: Trail) -> String {
        let minutes = max(5, 5 * whole(trail.walkingTime / 300))
        var parts = ["about \(totalNumber(trail.distance)) \(units.rawValue)\(trail.isLoop ? ", a loop" : " one way")"]
        if let climb = trail.climb { parts.append("\(height(roundedClimb(climb))) of climb") }
        parts.append(spokenDuration(Double(minutes * 60)))
        return parts.joined(separator: ", ")
    }

    private func roundedClimb(_ meters: Double) -> Double {
        let step = units == .miles ? 10 * 0.3048 : 5
        return (meters / step).rounded() * step
    }

    /// The size of a download, such as "0.7 MB".
    public func size(_ bytes: Int) -> String {
        let amount = Double(bytes) / 1e6
        return "\(amount < 9.95 ? decimal(max(amount, 0.1), places: 1) : grouped(amount)) MB"
    }

    /// Before a download, such as "~3 MB".
    public func expectedSize(_ bytes: Int) -> String { "~\(grouped(max(1, Double(bytes) / 1e6))) MB" }

    /// Fahrenheit with miles, Celsius with kilometers.
    public func temperature(_ celsius: Double) -> String {
        units == .miles ? "\(whole(celsius * 9 / 5 + 32))°F" : "\(whole(celsius))°C"
    }

    /// Miles or kilometers an hour, from meters per second.
    public func wind(_ speed: Double) -> String { "\(whole(speed * 3600 / units.length)) \(units == .miles ? "mph" : "km/h")" }

    public func percent(_ fraction: Double) -> String { "\(whole(fraction * 100))%" }
    public func heartRate(_ bpm: Double) -> String { "\(whole(bpm)) bpm" }
    public func energy(_ kilocalories: Double) -> String { "\(grouped(kilocalories)) cal" }

    /// Never crashes on a number that is too large to be one.
    private func whole(_ value: Double) -> Int { value.isFinite ? Int(min(max(value, -1e15), 1e15).rounded()) : 0 }
    /// With a comma every three digits.
    private func grouped(_ value: Double) -> String {
        let number = whole(value), digits = String(abs(number))
        let text = digits.enumerated().reduce(into: "") { text, digit in
            if digit.offset > 0, (digits.count - digit.offset) % 3 == 0 { text += "," }
            text.append(digit.element)
        }
        return number < 0 ? "-\(text)" : text
    }

    private func padded(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
    private func decimal(_ value: Double, places: Int) -> String {
        String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
