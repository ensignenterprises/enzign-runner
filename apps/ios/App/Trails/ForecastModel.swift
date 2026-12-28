import Foundation
import Observation
import OSLog
import RunnerCore

/// Where forecasts come from: the web, or made up in UI tests.
protocol ForecastSource: Sendable {
    /// Nil where the service has no forecast, such as outside the US.
    func forecast(latitude: Double, longitude: Double) async throws -> TrailForecast?
}

/// The US National Weather Service, which is free and needs no key. It sees
/// about which square kilometer of a trail someone looks at, and never where
/// the phone is.
struct WebForecastSource: ForecastSource {
    private static let service = URL(string: "https://api.weather.gov/")!

    func forecast(latitude: Double, longitude: Double) async throws -> TrailForecast? {
        async let warnings = alerts(latitude: latitude, longitude: longitude)
        guard let place = try await read(Self.service.appending(path: WeatherService.spotPath(latitude: latitude, longitude: longitude))) else { return nil }
        let spot = try WeatherService.spot(place)
        let address = Self.service.appending(path: WeatherService.hoursPath(spot)).appending(queryItems: [URLQueryItem(name: "units", value: "si")])
        guard let answer = try await read(address) else { return nil }
        let (hours, elevation) = try WeatherService.hours(answer)
        return TrailForecast(hours: hours, elevation: elevation, timeZone: spot.timeZone, readAt: .now, alerts: await warnings)
    }

    /// Nil when they can't be read. The forecast still helps without them.
    private func alerts(latitude: Double, longitude: Double) async -> [TrailForecast.Alert]? {
        let point = URLQueryItem(name: "point", value: WeatherService.alertsQuery(latitude: latitude, longitude: longitude))
        guard let data = try? await read(Self.service.appending(path: "alerts/active").appending(queryItems: [point])) else { return nil }
        return try? WeatherService.alerts(data)
    }

    /// Nil when there is nothing at the address.
    private func read(_ address: URL) async throws -> Data? {
        var request = URLRequest(url: address)
        // The service turns away requests that don't say which app they are from.
        request.setValue("EnzignRunner", forHTTPHeaderField: "User-Agent")
        for isLast in [false, true] {
            let (data, response) = try await URLSession.untraced.bytes(of: request, atMost: 4 << 20) { [200, 404, 500, 502, 503, 504].contains($0.statusCode) }
            switch response.statusCode {
            case 200: return data
            case 404: return nil
            default:
                // It often works the second time.
                guard !isLast else { throw URLError(.badServerResponse) }
                try await Task.sleep(for: .seconds(1))
            }
        }
        return nil
    }
}

/// The forecasts of trails that were opened. The last ones stay on the phone.
@MainActor @Observable
final class ForecastModel {
    private(set) var forecasts: [String: TrailForecast]
    /// Trails whose last try failed.
    private(set) var failed: Set<String> = []
    private let source: any ForecastSource
    private let file: ForecastFile
    /// Never includes a place.
    private let log = Logger(subsystem: "com.ensignenterprises.runner", category: "weather")

    init(source: any ForecastSource, file: URL) {
        let file = ForecastFile(url: file)
        self.source = source
        self.file = file
        forecasts = file.load(at: .now)
    }

    static func onThisPhone() -> ForecastModel {
        ForecastModel(source: WebForecastSource(), file: .privateFolder("Trails").appending(path: "weather.json", directoryHint: .notDirectory))
    }

    /// Reads it when there is none, or one of over half an hour. Call it only for a trail
    /// that is open, never for a list.
    func load(_ trail: Trail) async {
        guard forecasts[trail.id]?.isOld(at: .now) ?? true, let place = trail.forecastPlace else { return }
        failed.remove(trail.id)
        do {
            guard let new = try await source.forecast(latitude: place.latitude, longitude: place.longitude) else { return }
            forecasts[trail.id] = new
            try? file.save(forecasts, at: .now)
        } catch {
            // Another page was opened.
            guard !Task.isCancelled else { return }
            log.error("Reading a forecast failed: \(String(describing: type(of: error)), privacy: .public) \((error as NSError).code)")
            failed.insert(trail.id)
        }
    }
}
