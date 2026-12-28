#if canImport(HealthKit)
import Foundation
import HealthKit
import RunnerCore

extension HKWorkout {
    var activity: Activity { workoutActivityType == .hiking ? .hike : .run }

    /// Set by this app. Other apps use the same field for ids of their own,
    /// which match nothing here.
    var recordedID: UUID? {
        (metadata?[HKMetadataKeyExternalUUID] as? String).flatMap(UUID.init)
    }

    /// See `RunRecording.barometerAccuracy`. Every watch that runs a current
    /// watchOS has a barometer behind its heights. For other apps on a phone,
    /// nothing says where they come from.
    var barometerAccuracy: Double? {
        if sourceRevision.source == .default() { return RunRecorder.barometerAccuracy }
        return sourceRevision.productType?.hasPrefix("Watch") == true ? RoutePoint.worstAltitude : nil
    }

    var isIndoor: Bool { metadata?[HKMetadataKeyIndoorWorkout] as? Bool ?? false }

    var runningDistance: Double? {
        statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter())
    }

    /// Pauses by the runner and by Auto-Pause.
    var pauses: [Span] {
        var pauses: [Span] = []
        // The two kinds can overlap.
        var pausedAt: Double?, autoPausedAt: Double?
        func end(_ start: inout Double?, at time: Double) {
            if let start { pauses.append(Span(start: start, end: time)) }
            start = nil
        }
        for event in (workoutEvents ?? []).sorted(by: { $0.dateInterval.start < $1.dateInterval.start }) {
            let time = event.dateInterval.start.timeIntervalSince(startDate)
            switch event.type {
            case .pause: pausedAt = pausedAt ?? time
            case .resume: end(&pausedAt, at: time)
            case .motionPaused: autoPausedAt = autoPausedAt ?? time
            case .motionResumed: end(&autoPausedAt, at: time)
            default:
                break
            }
        }
        end(&pausedAt, at: endDate.timeIntervalSince(startDate))
        end(&autoPausedAt, at: endDate.timeIntervalSince(startDate))
        return pauses
    }

    var weather: Weather? {
        let temperature = metadata?[HKMetadataKeyWeatherTemperature] as? HKQuantity
        let humidity = metadata?[HKMetadataKeyWeatherHumidity] as? HKQuantity
        let condition = (metadata?[HKMetadataKeyWeatherCondition] as? NSNumber)
            .flatMap { HKWeatherCondition(rawValue: $0.intValue) }
        return Weather(
            temperature: temperature?.doubleValue(for: .degreeCelsius()),
            humidity: humidity?.doubleValue(for: .percent()),
            condition: condition.flatMap(Weather.Condition.init)
        )
    }
}

extension Weather.Condition {
    init?(_ condition: HKWeatherCondition) {
        switch condition {
        case .clear, .fair: self = .clear
        case .partlyCloudy, .mostlyCloudy, .cloudy: self = .cloudy
        case .foggy, .haze, .smoky, .dust: self = .fog
        case .windy, .blustery: self = .wind
        case .snow, .sleet, .freezingDrizzle, .freezingRain, .mixedRainAndHail, .mixedRainAndSnow,
             .mixedRainAndSleet, .mixedSnowAndSleet: self = .snow
        case .hail, .drizzle, .showers, .scatteredShowers: self = .rain
        case .thunderstorms, .tropicalStorm, .hurricane, .tornado: self = .storm
        default: return nil
        }
    }
}
#endif
