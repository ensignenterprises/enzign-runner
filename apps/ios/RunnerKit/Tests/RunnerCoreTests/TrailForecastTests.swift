import Foundation
import Testing
@testable import RunnerCore

private let denver = TimeZone(identifier: "America/Denver")!
/// Midnight in Denver.
private let monday = Date(timeIntervalSince1970: 1_782_712_800)

private func hour(
    _ number: Int, _ temperature: Double = 10, _ condition: Weather.Condition? = .clear, chance: Double? = 0, wind: Double? = 2
) -> TrailForecast.Hour {
    let start = monday + Double(number) * 3600
    return TrailForecast.Hour(
        start: start, end: start + 3600, isDay: (6..<18).contains(number % 24), temperature: temperature, condition: condition,
        chance: chance, wind: wind
    )
}

private func forecast(_ hours: [TrailForecast.Hour], readAt: Date = monday, alerts: [TrailForecast.Alert]? = []) -> TrailForecast {
    TrailForecast(hours: hours, elevation: 2000, timeZone: denver, readAt: readAt, alerts: alerts)
}

@Suite struct TrailForecastTests {
    @Test func readsTheWeatherService() throws {
        let spot = try WeatherService.spot(Data(#"{"properties": {"gridId": "TFX", "gridX": 97, "gridY": 60, "timeZone": "America/Denver"}}"#.utf8))
        #expect(spot == WeatherService.Spot(grid: "TFX/97,60", timeZone: denver))
        #expect(WeatherService.hoursPath(spot) == "gridpoints/TFX/97,60/forecast/hourly")
        #expect(WeatherService.spotPath(latitude: 45.5, longitude: -110.98) == "points/45.50,-110.98")

        let (hours, elevation) = try WeatherService.hours(Data(#"""
        {"properties": {"elevation": {"unitCode": "wmoUnit:m", "value": 2286.9}, "periods": [
          {"number": 1, "startTime": "2026-12-28T08:00:00-07:00", "endTime": "2026-12-28T09:00:00-07:00", "isDaytime": true,
           "temperature": -8, "temperatureUnit": "C", "probabilityOfPrecipitation": {"value": 40}, "windSpeed": "10 to 36 km/h",
           "shortForecast": "Chance Light Snow"},
          {"number": 2, "startTime": "2026-12-28T09:00:00-07:00", "endTime": "2026-12-28T10:00:00-07:00", "isDaytime": true,
           "temperature": 14, "temperatureUnit": "F", "probabilityOfPrecipitation": {"value": null}, "windSpeed": "", "shortForecast": ""}
        ]}}
        """#.utf8))
        #expect(elevation == 2286.9)
        #expect(hours[0].start == Date(timeIntervalSince1970: 1_798_470_000) && hours[0].isDay)
        #expect(hours[0].temperature == -8 && hours[0].condition == .snow && hours[0].chance == 0.4 && hours[0].wind == 10)
        #expect(hours[1].temperature == -10 && hours[1].condition == nil && hours[1].chance == nil && hours[1].wind == nil)
    }

    @Test func refusesAnswersThatMakeNoSense() {
        for text in ["", "{}", #"{"properties": {"gridId": "../x", "gridX": 1, "gridY": 2, "timeZone": "America/Denver"}}"#,
                     #"{"properties": {"gridId": "TFX", "gridX": 1, "gridY": 2, "timeZone": "Nowhere"}}"#] {
            #expect(throws: (any Error).self) { try WeatherService.spot(Data(text.utf8)) }
        }
        #expect(throws: (any Error).self) { try WeatherService.hours(Data(#"{"properties": {"periods": []}}"#.utf8)) }
        #expect(throws: (any Error).self) { try WeatherService.alerts(Data("<html>".utf8)) }
    }

    @Test func readsWords() {
        let known: [(String, Weather.Condition?)] = [
            ("Mostly Cloudy", .cloudy), ("Partly Sunny", .cloudy), ("Mostly Sunny", .clear), ("Clear", .clear),
            ("Slight Chance Snow Showers", .snow), ("Rain And Snow Likely", .snow), ("Chance Rain Showers", .rain),
            ("Showers And Thunderstorms", .storm), ("Patchy Fog", .fog), ("Sunny And Breezy", .wind), ("Frogs", nil),
        ]
        for (words, condition) in known { #expect(WeatherService.condition(words) == condition, "\(words)") }
        #expect(WeatherService.speed("10 mph").map { ($0 * 100).rounded() } == 447)
        #expect(WeatherService.speed("calm") == nil)
    }

    @Test func daysAreTheTrailsOwn() {
        let all = forecast((0..<48).map { hour($0, Double($0)) })
        let days = all.days(from: monday + 10.5 * 3600)
        #expect(days.map(\.start) == [monday, monday + 86_400])
        // The hour under way still counts.
        #expect(days[0].hours.count == 14 && days[0].low == 10 && days[0].high == 23)
        #expect(all.days(from: monday + 48 * 3600).isEmpty)
    }

    @Test func aDayShowsWhatToPlanFor() {
        func condition(_ hours: [TrailForecast.Hour]) -> Weather.Condition? { forecast(hours).days(from: monday).first?.condition }
        let clear = (6..<18).map { hour($0) }
        #expect(condition(clear) == .clear)
        #expect(condition(clear + [hour(18, 5, .storm)]) == .clear, "Only the night has it")
        #expect(condition(clear + [hour(14, 5, .storm, chance: 0.1)]) == .storm)
        #expect(condition(clear + [hour(14, 5, .rain, chance: 0.4)]) == .rain)
        #expect(condition(clear + [hour(14, 5, .rain, chance: 0.1)]) == .clear)
        #expect(condition([hour(20, 5, .cloudy)]) == .cloudy)
    }

    @Test func alertsEndAndShowOnce() {
        func alert(_ event: String, until hours: Double?) -> TrailForecast.Alert {
            TrailForecast.Alert(event: event, start: nil, end: hours.map { monday + $0 * 3600 })
        }
        let all = forecast([hour(0)], alerts: [alert("Wind Advisory", until: 1), alert("Winter Storm Warning", until: 9),
                                               alert("Winter Storm Warning", until: nil)])
        #expect(all.alerts(at: monday + 7200)?.map(\.event) == ["Winter Storm Warning"])
        #expect(forecast([hour(0)], alerts: nil).alerts(at: monday) == nil)
    }

    @Test func readsAlerts() throws {
        let found = try WeatherService.alerts(Data(#"""
        {"features": [{"properties": {"event": "Winter Storm Warning", "onset": "2026-12-28T17:00:00-07:00", "ends": null,
          "expires": "2026-12-29T05:00:00-07:00"}}]}
        """#.utf8))
        #expect(found.map(\.event) == ["Winter Storm Warning"] && found[0].end != nil)
    }

    @Test func asksAboutTheTopOfTheTrail() throws {
        let line = (0...10).map { RouteTrack.Place(latitude: 45 + Double($0) * 0.013, longitude: -111, distance: 0, time: 0) }
        func place(_ heights: [Double]) throws -> Double {
            try #require(Trail(id: "a", name: "A", area: nil, isLoop: false, heights: heights, line: line).forecastPlace).latitude
        }
        #expect(try place([1000, 1500, 2000]) == 45.13)
        #expect(try place([1000, 2000, 1500]) == 45.07)
        #expect(try place([]) == 45.07)
        // A straight trail over a hill has no point at the top.
        let straight = Trail(id: "b", name: "B", area: nil, isLoop: false, heights: [1000, 2000, 1000], line: [line[0], line[10]])
        #expect(straight.forecastPlace?.latitude == 45.07)
    }

    @Test func keepsTheLastOnes() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = ForecastFile(url: url)
        #expect(file.load(at: monday).isEmpty)
        let all = Dictionary(uniqueKeysWithValues: (0..<30).map { ("\($0)", forecast([hour(5)], readAt: monday - Double($0))) })
        try file.save(all, at: monday)
        let kept = file.load(at: monday)
        #expect(kept.count == ForecastFile.most && kept["0"] == all["0"] && kept["29"] == nil)
        // Nothing left to say.
        #expect(file.load(at: monday + 86_400).isEmpty)
        try Data("broken".utf8).write(to: url)
        #expect(file.load(at: monday).isEmpty)
    }

    @Test func getsOld() {
        let read = forecast([hour(0)])
        #expect(!read.isOld(at: monday + 60) && read.isOld(at: monday + 3600) && read.isOld(at: monday - 60))
        #expect(RunFormat(units: .miles).wind(10) == "22 mph" && RunFormat(units: .kilometers).wind(10) == "36 km/h")
    }
}
