/// Everything the app shows about one run or hike.
public struct RunAnalysis: Equatable, Sendable {
    public enum EnergySource: Equatable, Sendable {
        case recorded
        /// Worked out from distance, grade and body weight.
        case estimated
    }

    public var activity: Activity
    public var isIndoor: Bool
    public var total: Stretch
    /// In running order. Empty when the run has no elevation, such as a treadmill run.
    public var sections: [Section]
    /// All uphill, downhill and flat running added up, in that order.
    public var terrain: [TerrainTotal]
    /// Empty when only the total distance is known.
    public var points: [ChartPoint]
    /// Nil when there are no calories to show.
    public var energySource: EnergySource?
    var tracks: Tracks

    /// Nil when nothing measured the distance, such as some treadmill runs.
    public var knownDistance: Double? { total.distance > 0 ? total.distance : nil }

    /// Meters above the sea at the highest point. Nil when the height isn't known.
    public var highest: Double? { tracks.elevation?.heights.max() }

    public static func == (a: Self, b: Self) -> Bool {
        a.activity == b.activity && a.isIndoor == b.isIndoor && a.total == b.total && a.sections == b.sections && a.terrain == b.terrain
            && a.points == b.points && a.energySource == b.energySource
    }
}

public enum Terrain: String, CaseIterable, Codable, Sendable {
    case uphill, downhill, flat
}

/// The numbers for one continuous part of a run.
public struct Stretch: Equatable, Sendable {
    /// Meters from the start of the run.
    public var start: Double
    public var end: Double
    /// Seconds, pauses left out.
    public var time: Double
    /// For hikes this also leaves out rests. For runs it equals `time`.
    public var movingTime: Double
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    /// Kilocalories.
    public var energy: Double?
    /// Meters climbed and descended.
    public var gain: Double?
    public var loss: Double?
    /// Average slope: 0.05 is 5% uphill.
    public var grade: Double?
    /// The flat distance that takes the same effort, in meters.
    public var flatDistance: Double?

    public var distance: Double { end - start }
    /// Meters per second while moving.
    public var speed: Double { movingTime > 0 ? distance / movingTime : 0 }
    /// The speed on flat ground that takes the same effort. An estimate.
    public var flatSpeed: Double? {
        guard let flatDistance, movingTime > 0 else { return nil }
        return flatDistance / movingTime
    }
}

public struct Section: Equatable, Sendable {
    public var terrain: Terrain
    public var stretch: Stretch
}

public struct Split: Equatable, Sendable {
    /// 1 for the first mile or kilometer.
    public var number: Int
    /// False for a shorter last split.
    public var isFull: Bool
    public var stretch: Stretch
}

public struct TerrainTotal: Equatable, Sendable {
    public var terrain: Terrain
    public var distance: Double
    public var time: Double
    public var movingTime: Double
    public var averageHeartRate: Double?
    public var energy: Double?

    public var speed: Double { movingTime > 0 ? distance / movingTime : 0 }
}

/// One position on the charts.
public struct ChartPoint: Equatable, Sendable {
    public var distance: Double
    public var time: Double
    public var speed: Double
    public var altitude: Double?
    public var grade: Double?
    public var heartRate: Double?
    /// Kilocalories per minute.
    public var energyRate: Double?
}
