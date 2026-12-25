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

    /// Fahrenheit with miles, Celsius with kilometers.
    public func temperature(_ celsius: Double) -> String {
        units == .miles ? "\(whole(celsius * 9 / 5 + 32))°F" : "\(whole(celsius))°C"
    }

    public func percent(_ fraction: Double) -> String { "\(whole(fraction * 100))%" }
    public func heartRate(_ bpm: Double) -> String { "\(whole(bpm)) bpm" }
    public func energy(_ kilocalories: Double) -> String { "\(grouped(kilocalories)) cal" }

    private func whole(_ value: Double) -> Int { Int(value.rounded()) }
    /// With a comma for thousands.
    private func grouped(_ value: Double) -> String {
        let number = whole(value), digits = String(abs(number))
        let split = max(0, digits.count - 3)
        let text = split > 0 ? "\(digits.prefix(split)),\(digits.suffix(3))" : digits
        return number < 0 ? "-\(text)" : text
    }

    private func padded(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
    private func decimal(_ value: Double, places: Int) -> String {
        String(format: "%.\(places)f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}
