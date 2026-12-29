import RunnerCore
import RunnerHealth
import SwiftUI

struct RunView: View {
    let run: HealthRun
    /// The one a hike went along, if it is known.
    let trail: Trail?
    let source: any RunSource
    let history: HistoryModel
    /// The part that holds a record, lit when the page opens.
    let effort: BestEffort?
    /// How the page opens. Its eye button still shows them.
    let hidesEnds: Bool
    @State private var model = RunModel()
    @State private var isSharing = false
    @Environment(FriendsModel.self) private var friends
    @Environment(HikesModel.self) private var hikes
    @Environment(TrailsModel.self) private var trails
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
                RunDetails(loaded: loaded, run: run, trail: trail, history: history, format: format, effort: effort, hidesEnds: hidesEnds)
                    .navigationDestination(isPresented: $isSharing) {
                        ShareView(
                            copies: history.history.copies(of: run), loaded: loaded, trail: sharedTrail,
                            races: distances { history.isRace(run, over: $0) }, wrong: distances { history.isRejected(run, over: $0) },
                            friends: friends, format: format
                        )
                    }
                    .toolbar {
                        if run.activity == .hike, loaded.map != nil {
                            RoundBarItem {
                                NavigationLink(value: Page.draw(.along(run))) { SquareIcon(icon: "map-plus", isOn: true) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Make a trail")
                            }
                        }
                        RoundBarItem { shareButton }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load(run.id, from: source) }
    }

    /// The trail, if others may see it. A friend's file can be a recording that
    /// begins at their door, so it is never passed on.
    private var sharedTrail: Trail? {
        let counted = history.history.copies(of: run).first ?? run
        guard let trail = hikes.trails[counted.id] else { return nil }
        return OwnHikes.isOwn(trail.id) && trails.own.hike(trail.id)?.isMine != true ? nil : trail
    }

    private func distances(where isTrue: (Double) -> Bool) -> Set<Double> { Set(BestEffort.distances.filter(isTrue)) }

    /// The map takes the place of the title, so the page shows the date itself.
    private var title: Text {
        if case .ready(let loaded) = model.state, loaded.map != nil { return Text(verbatim: "") }
        return Text(run.startedAt, format: Theme.date)
    }

    private var shareButton: some View {
        Button { isSharing = true } label: { MainCircle(icon: "share", size: 36) }
            .buttonStyle(.plain)
            .accessibilityLabel("Share")
    }
}

private struct RunDetails: View {
    /// A record of this run, and where in the run it was.
    private struct Mark {
        let effort: BestEffort
        let isRace: Bool
        let stretch: Stretch
    }

    let loaded: RunModel.Loaded
    let trail: Trail?
    let history: HistoryModel
    let format: RunFormat
    /// The record this page was opened for, and the longest one the run holds.
    private let marks: [Mark]
    /// What else stands out.
    private let findings: [Finding]
    private let rivals: [Attempt]
    @State private var selected: Stretch?
    /// Stays after the finger lifts, so the map can be looked at.
    @State private var cursor: Double?
    @State private var touch: Double?
    @State private var metric = Metric.pace
    @State private var hidesEnds: Bool
    @State private var isReplaying = false
    /// Nil until it is worked out, and without earlier runs on the same route.
    @State private var race: Race?

    init(
        loaded: RunModel.Loaded, run: HealthRun, trail: Trail?, history: HistoryModel, format: RunFormat, effort: BestEffort?,
        hidesEnds: Bool
    ) {
        self.loaded = loaded
        self.trail = trail
        self.history = history
        self.format = format
        let found = history.findings(of: run)
        var records = effort.map { [(effort: $0, isRace: history.isRace(run, over: $0.distance))] } ?? []
        for case .record(let record, let isRace) in found where record.effort.distance != effort?.distance {
            records.append((effort: record.effort, isRace: isRace))
        }
        marks = records.map { Mark(effort: $0.effort, isRace: $0.isRace, stretch: loaded.analysis.stretch(of: $0.effort)) }
        findings = found.filter { $0.place != nil }
        rivals = history.rivals(of: run)
        _selected = State(initialValue: effort == nil ? nil : marks.first?.stretch)
        _hidesEnds = State(initialValue: hidesEnds)
    }

    private var run: RunAnalysis { loaded.analysis }

    var body: some View {
        if let map = loaded.map {
            MapPage(height: 330) {
                RunMap(
                    map: map, shown: loaded.shownMap(hidingEnds: hidesEnds), selected: selected, cursor: cursor,
                    metric: $metric, hidesEnds: $hidesEnds
                ) { isReplaying = true }
            } content: {
                page { mapHeader(map) }
            }
            .task(id: rivals) {
                race = rivals.isEmpty ? nil : await history.race(run, on: map.track, against: rivals)
            }
            // Named here, or the cover would open with the race it had before:
            // SwiftUI makes it again only for state that the page itself reads.
            .fullScreenCover(isPresented: $isReplaying) { [race] in
                if let shown = loaded.shownMap(hidingEnds: hidesEnds), let replay = shown.replay {
                    ReplayView(
                        map: shown, replay: replay, strip: loaded.strip, startedAt: loaded.recording.startedAt, race: race,
                        format: format
                    )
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
            if let trail { trailLink(trail) }
            if !marks.isEmpty || !findings.isEmpty { chips }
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
            // The name of the trail is from there.
            if trail != nil { MapCredit().frame(maxWidth: .infinity) }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .onChange(of: touch) { _, touch in
            if let touch { cursor = min(max(touch, 0), run.total.distance) }
        }
        .onChange(of: selected) { cursor = nil }
    }

    /// A hike's name is its trail's.
    private func trailLink(_ trail: Trail) -> some View {
        NavigationLink(value: Page.trail(trail.id)) {
            HStack(spacing: 12) {
                Icon("signpost").foregroundStyle(Theme.route)
                Text(trail.name).font(Theme.serif(.title3)).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Icon("chevron-right").foregroundStyle(Theme.muted)
            }
            .foregroundStyle(Theme.ink)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(trail.name)
        .accessibilityHint("Opens the trail")
        .accessibilityIdentifier("trail of hike")
    }

    // MARK: What stands out

    /// On one line when they fit.
    private var chips: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { markToggles; findingLinks }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { markToggles }
                HStack(spacing: 8) { findingLinks }
            }
            VStack(alignment: .leading, spacing: 8) { markToggles; findingLinks }
        }
    }

    private var markToggles: some View {
        ForEach(marks, id: \.effort.distance) { mark in recordToggle(mark) }
    }

    private var findingLinks: some View {
        ForEach(findings, id: \.self) { finding in
            if let place = finding.place {
                NavigationLink(value: Page.place(place, hidesEnds: hidesEnds)) {
                    Chip(icon: finding.icon, text: finding.text(format))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(finding.name)
                .accessibilityValue(finding.spoken(format))
                .accessibilityIdentifier("finding")
            }
        }
    }

    /// Lights the record on the map and the charts, or shows the whole run.
    private func recordToggle(_ mark: Mark) -> some View {
        let isOn = selected == mark.stretch, name = format.recordDistance(mark.effort.distance)
        return Button { selected = isOn ? nil : mark.stretch } label: {
            Chip(
                icon: mark.isRace ? "medal" : "timer",
                text: "\(name)  \(format.recordTime(mark.effort, isRace: mark.isRace))", isOn: isOn
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Record over \(name)")
        .accessibilityValue(format.spokenRecordTime(mark.effort, isRace: mark.isRace))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Header

    private var plainHeader: some View {
        HStack {
            BigDistance(meters: run.knownDistance, format: format)
            Spacer()
            if let outline = loaded.outline {
                RouteView(shape: outline, lineWidth: 2).foregroundStyle(Theme.route).frame(width: 96, height: 96)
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
