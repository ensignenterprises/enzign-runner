import Foundation

public enum Activity: String, Codable, CaseIterable, Sendable {
    case run, hike
}

/// A run or hike as a device recorded it. Every time is in seconds from `startedAt`,
/// pauses included.
public struct RunRecording: Codable, Equatable, Sendable {
    public var activity: Activity
    /// On a treadmill, or anywhere else without GPS.
    public var isIndoor: Bool
    public var startedAt: Date
    public var elapsed: Double
    /// The total the device reported, in meters.
    public var totalDistance: Double?
    public var route: [RoutePoint]
    /// Heights in `route` with this vertical accuracy or better come from a
    /// barometer. Nil when none are known to.
    public var barometerAccuracy: Double?
    public var distance: [Measured]
    /// Active energy, in kilocalories.
    public var energy: [Measured]
    public var heartRate: [HeartRateSample]
    public var pauses: [Span]
    public var weather: Weather?

    public init(
        activity: Activity = .run,
        isIndoor: Bool = false,
        startedAt: Date,
        elapsed: Double,
        totalDistance: Double? = nil,
        route: [RoutePoint] = [],
        barometerAccuracy: Double? = nil,
        distance: [Measured] = [],
        energy: [Measured] = [],
        heartRate: [HeartRateSample] = [],
        pauses: [Span] = [],
        weather: Weather? = nil
    ) {
        self.activity = activity
        self.isIndoor = isIndoor
        self.startedAt = startedAt
        self.elapsed = elapsed
        self.totalDistance = totalDistance
        self.route = route
        self.barometerAccuracy = barometerAccuracy
        self.distance = distance
        self.energy = energy
        self.heartRate = heartRate
        self.pauses = pauses
        self.weather = weather
    }
}

public struct RoutePoint: Codable, Equatable, Sendable {
    public var time: Double
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double
    /// Horizontal accuracy in meters. Negative means the position is invalid.
    public var accuracy: Double
    /// Vertical accuracy in meters. Zero or less means the altitude is invalid.
    public var altitudeAccuracy: Double

    public init(
        time: Double, latitude: Double, longitude: Double, altitude: Double,
        accuracy: Double, altitudeAccuracy: Double
    ) {
        self.time = time
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.accuracy = accuracy
        self.altitudeAccuracy = altitudeAccuracy
    }

    /// Good enough to measure distance with.
    var isUsable: Bool { accuracy >= 0 && accuracy <= 50 }
    var hasAltitude: Bool { altitudeAccuracy > 0 && altitudeAccuracy <= Self.worstAltitude }
    /// Meters. Anything less accurate doesn't count as an altitude.
    public static let worstAltitude = 30.0

    /// Meters to the nearest point of a straight line, for lines of a few kilometers.
    func distance(toLineFrom a: RoutePoint, to b: RoutePoint) -> Double {
        let north = 111_195.0, east = north * cos(latitude * .pi / 180)
        let ax = (a.longitude - longitude) * east, ay = (a.latitude - latitude) * north
        let bx = (b.longitude - longitude) * east, by = (b.latitude - latitude) * north
        let dx = bx - ax, dy = by - ay, length = dx * dx + dy * dy
        let share = length > 0 ? min(1, max(0, -(ax * dx + ay * dy) / length)) : 0
        return hypot(ax + share * dx, ay + share * dy)
    }

    /// Meters along the ground to another point.
    func distance(to other: RoutePoint) -> Double {
        let radius = 6_371_008.8
        let lat1 = latitude * .pi / 180, lat2 = other.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = pow(sin(dLat / 2), 2) + cos(lat1) * cos(lat2) * pow(sin(dLon / 2), 2)
        return 2 * radius * asin(min(1, a.squareRoot()))
    }
}

public struct Span: Codable, Equatable, Sendable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

/// An amount that built up over a span, such as calories or meters.
public struct Measured: Codable, Equatable, Sendable {
    public var span: Span
    public var amount: Double

    public init(start: Double, end: Double, amount: Double) {
        span = Span(start: start, end: end)
        self.amount = amount
    }
}

public struct HeartRateSample: Codable, Equatable, Sendable {
    public var time: Double
    public var bpm: Double

    public init(time: Double, bpm: Double) {
        self.time = time
        self.bpm = bpm
    }
}
