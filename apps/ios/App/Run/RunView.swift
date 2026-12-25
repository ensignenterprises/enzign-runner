import RunnerCore
import RunnerHealth
import SwiftUI

struct RunView: View {
    let run: HealthRun
    let source: any RunSource
    /// The part that holds a record, lit when the page opens.
    let effort: BestEffort?
    let isRace: Bool
    /// How the page opens. Its eye button still shows them.
    let hidesEnds: Bool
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
                RunDetails(loaded: loaded, format: format, effort: effort, isRace: isRace, hidesEnds: hidesEnds)
                    .navigationDestination(isPresented: $isSharing) { ShareView(loaded: loaded, format: format) }
                    .toolbar { shareButton }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load(run.id, from: source) }
    }

    /// The map takes the place of the title, so the page shows the date itself.
    private var title: Text {
        if case .ready(let loaded) = model.state, loaded.map != nil { return Text(verbatim: "") }
        return Text(run.startedAt, format: Theme.date)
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
    let isRace: Bool
    /// The effort this page was opened for, and where in the run it was.
    private let record: (effort: BestEffort, stretch: Stretch)?
    @State private var selected: Stretch?
    /// Stays after the finger lifts, so the map can be looked at.
    @State private var cursor: Double?
    @State private var touch: Double?
    @State private var metric = Metric.pace
    @State private var hidesEnds: Bool
    @State private var isReplaying = false
    @State private var isPastMap = false

    init(loaded: RunModel.Loaded, format: RunFormat, effort: BestEffort?, isRace: Bool, hidesEnds: Bool) {
        self.loaded = loaded
        self.format = format
        self.isRace = isRace
        record = effort.map { ($0, loaded.analysis.stretch(of: $0)) }
        _selected = State(initialValue: record?.stretch)
        _hidesEnds = State(initialValue: hidesEnds)
    }

    private var run: RunAnalysis { loaded.analysis }

    var body: some View {
        if let map = loaded.map {
            ScrollView {
                VStack(spacing: 0) {
                    RunMap(
                        map: map, shown: loaded.shownMap(hidingEnds: hidesEnds), selected: selected, cursor: cursor,
                        metric: $metric, hidesEnds: $hidesEnds
                    ) { isReplaying = true }
                        .frame(height: 330)
                        .background { scrollWatch }
                    page { mapHeader(map) }
                }
            }
            .modifier(MapUnderBar(isPastMap: isPastMap))
            .fullScreenCover(isPresented: $isReplaying) {
                if let shown = loaded.shownMap(hidingEnds: hidesEnds), let replay = shown.replay {
                    ReplayView(map: shown, replay: replay, strip: loaded.strip, format: format)
                }
            }
        } else {
            ScrollView {
                page { plainHeader }
            }
        }
    }

    private func page(@ViewBuilder header: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            header()
            if let record { recordToggle(record.effort, at: record.stretch) }
            RunFigures(run: run, weather: loaded.recording.weather, format: format)
            VStack(spacing: 14) {
                ForEach(loaded.charts, id: \.metric) { series in
                    MetricChart(
                        series: series, length: run.total.distance,
                        selected: selected.map { $0.start...$0.end },
                        readout: readout(series.metric), cursor: cursor, touch: $touch
                    )
                }
            }
            PartsTable(run: run, format: format, selected: $selected)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .onChange(of: touch) { _, touch in
            if let touch { cursor = min(max(touch, 0), run.total.distance) }
        }
        .onChange(of: selected) { cursor = nil }
    }

    /// Says which record is lit, and turns it off to see the whole run.
    private func recordToggle(_ effort: BestEffort, at stretch: Stretch) -> some View {
        let isOn = selected == stretch, name = format.recordDistance(effort.distance)
        return Button { selected = isOn ? nil : stretch } label: {
            HStack(spacing: 8) {
                Icon(isRace ? "medal" : "timer", size: 16)
                Text("\(name)  \(format.recordTime(effort, isRace: isRace))").monospacedDigit()
            }
            .font(.subheadline)
            .foregroundStyle(isOn ? Theme.ink : Theme.muted)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(isOn ? Theme.surface : .clear, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(isOn ? Theme.lineStrong : Theme.line) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Record over \(name)")
        .accessibilityValue(format.spokenRecordTime(effort, isRace: isRace))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var plainHeader: some View {
        HStack {
            BigDistance(meters: run.knownDistance, format: format)
            Spacer()
            if let outline = loaded.outline {
                RouteView(shape: outline, lineWidth: 2).foregroundStyle(Theme.ink).frame(width: 96, height: 96)
            }
        }
    }

    private func mapHeader(_ map: RouteMap) -> some View {
        // Large text needs a line for each.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline) {
                datedDistance
                Spacer(minLength: 16)
                legend(map)
            }
            VStack(alignment: .leading, spacing: 8) {
                datedDistance
                legend(map)
            }
        }
    }

    private var datedDistance: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(loaded.recording.startedAt, format: Theme.date).font(.subheadline).foregroundStyle(Theme.muted)
            BigDistance(meters: run.knownDistance, format: format)
        }
    }

    @ViewBuilder private func legend(_ map: RouteMap) -> some View {
        if let shading = map.shadings.first(where: { $0.metric == metric }) {
            MapLegend(shading: shading, format: format)
        }
    }

    /// Notices when the map has scrolled away and only text is under the bar.
    private var scrollWatch: some View {
        GeometryReader { area in
            Color.clear.onChange(of: area.frame(in: .global).maxY < 110) { _, isPast in isPastMap = isPast }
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

/// Lets the map run under the status bar and the navigation bar. Once the map
/// is gone the bar gets a background, so text doesn't show through it.
private struct MapUnderBar: ViewModifier {
    let isPastMap: Bool

    func body(content: Content) -> some View {
        let bar: Visibility = isPastMap ? .visible : .hidden
        let page = content
            .ignoresSafeArea(edges: .top)
            .toolbarBackground(Theme.paper, for: .navigationBar)
            .toolbarBackground(bar, for: .navigationBar)
        // iOS 26 blurs what is under the bar, which would cover the map.
        if #available(iOS 26, *) {
            page.scrollEdgeEffectHidden(true, for: .top)
        } else {
            page
        }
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
