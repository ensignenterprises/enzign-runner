#if DEBUG
import Foundation
import RunnerCore

/// Made-up weather for five days, starting now: sun, then snow with an alert.
struct SampleForecastSource: ForecastSource {
    func forecast(latitude: Double, longitude: Double) async throws -> TrailForecast? {
        var calendar = Calendar(identifier: .gregorian)
        let zone = TimeZone(identifier: "America/New_York") ?? .gmt
        calendar.timeZone = zone
        let first = calendar.dateInterval(of: .hour, for: .now)?.start ?? .now
        let skies: [(Weather.Condition, Double)] = [(.clear, 0), (.snow, 0.7), (.cloudy, 0.1), (.wind, 0), (.rain, 0.4)]
        let hours = (0..<120).map { number in
            let start = first + Double(number) * 3600, hour = calendar.component(.hour, from: start)
            let day = calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: start).day ?? 0
            let (sky, chance) = skies[day % skies.count]
            return TrailForecast.Hour(
                start: start, end: start + 3600, isDay: (7..<17).contains(hour),
                temperature: -4 - 6 * cos(Double(hour - 3) / 24 * 2 * .pi) + Double(day), condition: sky, chance: chance, wind: 3 + Double(day) * 2
            )
        }
        return TrailForecast(
            hours: hours, elevation: 1340, timeZone: zone, readAt: .now,
            alerts: [TrailForecast.Alert(event: "Winter Storm Watch", start: first + 86_400, end: first + 172_800)]
        )
    }
}

extension ForecastModel {
    static func forSamples() -> ForecastModel {
        ForecastModel(source: SampleForecastSource(), file: .emptyForSamples("SampleWeather").appending(path: "weather.json"))
    }
}
#endif
