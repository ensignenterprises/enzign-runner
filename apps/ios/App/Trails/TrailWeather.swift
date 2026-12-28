import RunnerCore
import SwiftUI

/// The weather to come at the top of a trail: alerts, the days, and the hours
/// of the chosen day.
struct TrailWeather: View {
    let trail: Trail
    let format: RunFormat
    /// Nil until someone taps a day, which shows the first.
    @State private var chosen: Date?
    @Environment(ForecastModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // Moves on from hours that are over while the page is open.
        TimelineView(.everyMinute) { time in
            VStack(alignment: .leading, spacing: 12) {
                let days = model.forecasts[trail.id]?.days(from: time.date) ?? []
                if let forecast = model.forecasts[trail.id], let first = days.first {
                    let day = days.first { $0.start == chosen } ?? first
                    alerts(forecast.alerts(at: time.date), at: time.date, forecast.timeZone)
                    strip(days, day, forecast.timeZone)
                    hours(day, forecast.timeZone)
                    about(forecast, at: time.date)
                } else if model.failed.contains(trail.id) {
                    retry
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Also when the app comes back, such as in the morning. A page that
        // stays open must not miss a new alert.
        .task(id: scenePhase) {
            while scenePhase == .active, !Task.isCancelled {
                await model.load(trail)
                try? await Task.sleep(for: .seconds(300))
            }
        }
    }

    @ViewBuilder private func alerts(_ alerts: [TrailForecast.Alert]?, at now: Date, _ zone: TimeZone) -> some View {
        if let alerts {
            ForEach(alerts, id: \.event) { alert in
                // When it begins, unless it has.
                let start = alert.start.flatMap { $0 > now ? $0.formatted(Self.style(.dateTime.weekday(.abbreviated).hour(), zone)) : nil }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Icon("triangle-alert", size: 18).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                    Text(alert.event)
                    if let start { Text(start).foregroundStyle(Theme.muted) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Alert: \(alert.event)\(start.map { ", from \($0)" } ?? "")")
            }
        } else {
            Figure(icon: "triangle-alert", label: "Problem", value: "Alerts unavailable").foregroundStyle(Theme.muted)
        }
    }

    private func strip(_ days: [TrailForecast.Day], _ day: TrailForecast.Day, _ zone: TimeZone) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(days) { one in
                    let isOn = one.start == day.start
                    Button { chosen = one.start } label: {
                        VStack(spacing: 6) {
                            Text(one.start.formatted(Self.style(.dateTime.weekday(.abbreviated), zone))).foregroundStyle(Theme.muted)
                            Icon(one.condition?.icon ?? "thermometer", size: 22)
                            Text(format.temperature(one.high))
                            Text(format.temperature(one.low)).foregroundStyle(Theme.muted)
                            chance(one.chance)
                        }
                        .font(.subheadline)
                        .monospacedDigit()
                        .padding(.vertical, 10)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 64)
                        .background(isOn ? Theme.surface : .clear, in: .rect(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).stroke(isOn ? Theme.lineStrong : Theme.line) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(one, zone))
                    .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("weather day")
                }
            }
            // The border would be cut off.
            .padding(1)
        }
    }

    private func hours(_ day: TrailForecast.Day, _ zone: TimeZone) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                ForEach(day.hours, id: \.start) { hour in
                    VStack(spacing: 6) {
                        Text(hour.start.formatted(Self.style(.dateTime.hour(), zone))).foregroundStyle(Theme.muted)
                        Icon(hour.icon, size: 18)
                        Text(format.temperature(hour.temperature))
                        chance(hour.chance)
                        Text(hour.wind.map(format.wind) ?? "–").foregroundStyle(Theme.muted)
                    }
                    .fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spoken(hour, zone))
                }
            }
            .font(.footnote)
            .monospacedDigit()
        }
        // Another day starts at its first hour.
        .id(day.start)
    }

    /// Keeps its line when there is none, so that the others stay level.
    private func chance(_ share: Double?) -> some View {
        HStack(spacing: 2) {
            Icon("droplet", size: 12)
            Text(format.percent(share ?? 0))
        }
        .font(.footnote)
        .foregroundStyle(Theme.muted)
        .opacity(share ?? 0 < 0.05 ? 0 : 1)
    }

    /// Whose forecast it is, for which height, and how old when that matters.
    private func about(_ forecast: TrailForecast, at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                if let elevation = forecast.elevation {
                    Figure(icon: "mountain", label: "Forecast for", value: format.trailClimb(elevation)).fixedSize()
                }
                if now.timeIntervalSince(forecast.readAt) > 2 * 3600 {
                    let style = Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .abbreviated)
                    Figure(icon: "history", label: "Updated", value: forecast.readAt.formatted(style)).fixedSize()
                }
            }
            Text("National Weather Service")
        }
        .font(.footnote)
        .foregroundStyle(Theme.muted)
    }

    private var retry: some View {
        Button { Task { await model.load(trail) } } label: {
            HStack(spacing: 8) {
                Icon("refresh-cw", size: 18)
                Text("Weather")
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.muted)
        .accessibilityLabel("Weather unavailable. Try again")
    }

    private func spoken(_ day: TrailForecast.Day, _ zone: TimeZone) -> String {
        let parts: [String?] = [
            day.start.formatted(Self.style(.dateTime.weekday(.wide), zone)), day.condition?.rawValue,
            "high \(format.temperature(day.high))", "low \(format.temperature(day.low))",
        ]
        return (parts + rest(day.chance, day.wind)).compactMap { $0 }.joined(separator: ", ")
    }

    private func spoken(_ hour: TrailForecast.Hour, _ zone: TimeZone) -> String {
        let parts: [String?] = [
            hour.start.formatted(Self.style(.dateTime.hour(), zone)), hour.condition?.rawValue, format.temperature(hour.temperature),
        ]
        return (parts + rest(hour.chance, hour.wind)).compactMap { $0 }.joined(separator: ", ")
    }

    private func rest(_ chance: Double?, _ wind: Double?) -> [String?] {
        [chance.flatMap { $0 < 0.05 ? nil : "\(format.percent($0)) chance of rain or snow" }, wind.map { "wind \(format.wind($0))" }]
    }

    /// In the trail's time, which may not be the phone's. Only for `formatted`:
    /// a `Text` with a format goes back to the phone's.
    private static func style(_ style: Date.FormatStyle, _ zone: TimeZone) -> Date.FormatStyle {
        var style = style
        style.timeZone = zone
        return style
    }
}

private extension TrailForecast.Hour {
    var icon: String { condition == .clear && !isDay ? "moon" : condition?.icon ?? "thermometer" }
}
