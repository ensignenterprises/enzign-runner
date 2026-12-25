import RunnerCore
import RunnerHealth
import SwiftUI

struct RunView: View {
    let run: HealthRun
    let source: any RunSource
    @State private var model = RunModel()
    @State private var isSharing = false
    private let format = RunFormat.current

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                ProgressView()
            case .failed:
                EmptyStateView(icon: "rotate-cw", action: "Try again") {
                    Task { await model.load(run.id, from: source) }
                }
            case .ready(let loaded):
                RunDetails(loaded: loaded, format: format)
                    .navigationDestination(isPresented: $isSharing) { ShareView(loaded: loaded, format: format) }
                    .toolbar { shareButton }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(run.startedAt, format: Theme.date))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load(run.id, from: source) }
    }
}

extension RunView {
    @ToolbarContentBuilder private var shareButton: some ToolbarContent {
        // iOS 26 puts toolbar buttons in a glass capsule, which cuts off the circle.
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarTrailing) { shareLabel }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) { shareLabel }
        }
    }

    private var shareLabel: some View {
        Button { isSharing = true } label: { GoldCircle(icon: "share", size: 36) }
            .buttonStyle(.plain)
            .accessibilityLabel("Share")
    }
}

private struct RunDetails: View {
    let loaded: RunModel.Loaded
    let format: RunFormat
    @State private var selected: Stretch?
    @State private var cursor: Double?

    private var run: RunAnalysis { loaded.analysis }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    BigDistance(meters: run.knownDistance, format: format)
                    Spacer()
                    if let outline = loaded.outline {
                        RouteView(shape: outline, lineWidth: 2).foregroundStyle(Theme.ink).frame(width: 96, height: 96)
                    }
                }
                RunFigures(run: run, weather: loaded.recording.weather, format: format)
                VStack(spacing: 14) {
                    ForEach(loaded.charts, id: \.metric) { series in
                        MetricChart(
                            series: series, length: run.total.distance,
                            selected: selected.map { $0.start...$0.end },
                            readout: readout(series.metric), cursor: $cursor
                        )
                    }
                }
                PartsTable(run: run, format: format, selected: $selected)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func readout(_ metric: Metric) -> String? {
        if let cursor {
            let index = min(max(Int((cursor / 10).rounded()), 0), run.points.count - 1)
            return run.points.indices.contains(index) ? metric.text(at: run.points[index], format: format) : nil
        }
        return selected.flatMap { metric.text(for: $0, format: format) }
    }
}

private struct RunFigures: View {
    let run: RunAnalysis
    let weather: Weather?
    let format: RunFormat
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let columns = Array(
            repeating: GridItem(.flexible(), alignment: .leading), count: textSize.isAccessibilitySize ? 2 : 3
        )
        LazyVGrid(columns: columns, spacing: 12) {
            Figure(icon: "clock", label: "Time", value: format.duration(run.total.time))
            if run.total.time - run.total.movingTime >= 60 {
                Figure(icon: "footprints", label: "Moving time", value: format.duration(run.total.movingTime))
            }
            if let pace = format.pace(run.total.speed) { Figure(icon: "gauge", label: "Pace", value: pace) }
            if let bpm = run.total.averageHeartRate {
                Figure(icon: "heart-pulse", label: "Average heart rate", value: format.heartRate(bpm))
            }
            if let energy = run.total.energy {
                Figure(
                    icon: "flame", label: run.energySource == .estimated ? "Estimated calories" : "Calories",
                    value: (run.energySource == .estimated ? "~" : "") + format.energy(energy)
                )
            }
            if let gain = run.total.gain { Figure(icon: "mountain", label: "Climbed", value: format.height(gain)) }
            if let weather, let temperature = weather.temperature {
                Figure(icon: weather.icon, label: "Temperature", value: format.temperature(temperature))
            }
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
    }
}
