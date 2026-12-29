import RunnerCore
import SwiftUI

/// The picture that gets shared. It must only show the hidden-ends route.
struct ShareCard: View {
    static let width: CGFloat = 340

    let run: RunAnalysis
    let startedAt: Date
    let route: SharedOutline?
    let weather: Weather?
    let showsHills: Bool
    let format: RunFormat
    /// Shown in the place of the whole run's.
    var numbers: SharedOuting?

    private var time: Double { numbers?.seconds ?? run.total.time }
    private var movingTime: Double { numbers?.movingSeconds ?? run.total.movingTime }
    private var speed: Double {
        guard let numbers else { return run.total.speed }
        return numbers.movingSeconds > 0 ? (numbers.meters ?? 0) / numbers.movingSeconds : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .lastTextBaseline) {
                BigDistance(meters: numbers == nil ? run.knownDistance : numbers?.meters, format: format)
                Spacer()
                Text(startedAt, format: Theme.date).foregroundStyle(Theme.muted)
            }
            if let route {
                RouteView(shape: route.shape, lineWidth: 2.5).frame(height: 190).padding(.vertical, 8)
            }
            HStack {
                Figure(icon: "clock", label: "Time", value: format.duration(time))
                Spacer()
                // The pace leaves out rests, so show the time it comes from.
                if time - movingTime >= 60 {
                    Figure(icon: "footprints", label: "Moving time", value: format.duration(movingTime))
                    Spacer()
                }
                if let pace = format.pace(speed) { Figure(icon: "gauge", label: "Pace", value: pace) }
            }
            if let weather { weatherRow(weather) }
            if showsHills { hills }
            Text("Enzign Runner").font(Theme.serif(.footnote)).foregroundStyle(Theme.muted).padding(.top, 4)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
        .padding(20)
        .frame(width: Self.width)
        .background(Theme.surface)
        // The picture looks the same whatever text size the phone uses.
        .dynamicTypeSize(.large)
    }

    private func weatherRow(_ weather: Weather) -> some View {
        HStack {
            if let temperature = weather.temperature {
                Figure(icon: weather.icon, label: "Temperature", value: format.temperature(temperature))
            }
            Spacer()
            if let humidity = weather.humidity {
                Figure(icon: "droplet", label: "Humidity", value: format.percent(humidity))
            }
        }
    }

    private var hills: some View {
        let longest = max(run.terrain.map(\.distance).max() ?? 0, 1)
        return VStack(spacing: 8) {
            ForEach(run.terrain, id: \.terrain) { part in
                HStack(spacing: 8) {
                    Icon(part.terrain.icon, size: 16).foregroundStyle(Theme.muted)
                    UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                        .fill(Theme.lineStrong)
                        .frame(width: 96 * part.distance / longest, height: 8)
                    Spacer(minLength: 0)
                    Text(format.distance(part.distance))
                    Text(format.paceNumber(part.speed) ?? "–").frame(width: 60, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(part.terrain.name): \(format.distance(part.distance)), \(format.pace(part.speed) ?? "")")
            }
        }
        .monospacedDigit()
    }
}
