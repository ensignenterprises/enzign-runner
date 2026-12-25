import RunnerCore
import RunnerHealth
import SwiftUI

struct ActivityView: View {
    let model: ActivityModel
    let record: RecordModel
    @State private var path: [HealthRun] = []
    @Environment(\.scenePhase) private var scenePhase
    private let format = RunFormat.current

    var body: some View {
        NavigationStack(path: $path) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom) { recordButton }
                .background(Theme.paper)
                .navigationDestination(for: HealthRun.self) { RunView(run: $0, source: model.source) }
        }
        .tint(Theme.ink)
        .task(id: scenePhase) {
            // During a run the list is out of sight, and reading it costs battery.
            guard scenePhase == .active, !record.isOpen else { return }
            await model.refresh()
            await record.wake()
            await model.refresh()
        }
        .fullScreenCover(isPresented: .constant(record.isOpen)) {
            RecordView(model: record)
        }
        .onChange(of: record.finished) { _, id in
            guard let id else { return }
            Task {
                await model.refresh()
                if let run = model.run(recordedAs: id) { path = [run] }
            }
        }
    }

    private var recordButton: some View {
        Button { record.open() } label: { GoldCircle(icon: "play", size: 60) }
            .buttonStyle(.plain)
            .accessibilityLabel("Record")
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.paper)
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView()
        case .needsAccess:
            EmptyStateView(icon: "heart-pulse", action: "Connect Health", isMain: false) { Task { await model.allowAccess() } }
        case .failed:
            EmptyStateView(icon: "rotate-cw", action: "Try again", isMain: false) { Task { await model.refresh() } }
        case .ready where model.runs.isEmpty:
            // Health never says whether access was refused, so offer the place to check.
            EmptyStateView(icon: "footprints", action: "Open Health", text: "No runs or hikes", isMain: false) {
                if let url = URL(string: "x-apple-health://") { UIApplication.shared.open(url) }
            }
        case .ready:
            list
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                WeekView(week: model.week, format: format)
                    .padding(.bottom, 20)
                ForEach(model.runs) { run in
                    NavigationLink(value: run) {
                        RunRow(run: run, outline: model.outlines[run.id], format: format)
                    }
                    .buttonStyle(.plain)
                    .task { await model.appeared(run) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
        }
        .refreshable { await model.refresh() }
    }
}

private struct WeekView: View {
    let week: PeriodTotals
    let format: RunFormat

    var body: some View {
        let longest = max(week.bars.compactMap(\.meters).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 20) {
            BigDistance(meters: week.meters, format: format)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(week.bars) { day in
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                        .fill(Calendar.current.isDateInToday(day.id) ? Theme.ink : Theme.lineStrong)
                        .frame(height: max(2, 72 * (day.meters ?? 0) / longest))
                }
            }
            .frame(height: 72, alignment: .bottom)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week: \(week.meters.map(format.distance) ?? "no distance")")
    }
}

private struct RunRow: View {
    let run: HealthRun
    let outline: RouteShape?
    let format: RunFormat

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let outline {
                    RouteView(shape: outline)
                } else {
                    Icon(run.activity.icon, size: 24)
                }
            }
            .foregroundStyle(Theme.muted)
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(run.distance.map(format.distance) ?? "–")
                        .font(Theme.serif(.title3))
                    if run.activity == .hike { Icon("footprints", size: 16).foregroundStyle(Theme.muted) }
                }
                Text(run.startedAt, format: Theme.date).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(format.duration(run.time))
                Text(pace ?? " ").foregroundStyle(Theme.muted)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(run.activity == .hike ? "Hike" : "Run"), \(run.distance.map(format.distance) ?? ""), \(run.startedAt, format: Theme.date)"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("run")
    }

    /// A hike's time includes rests here, so its pace would be wrong.
    private var pace: String? {
        guard run.activity == .run, run.time > 0 else { return nil }
        return run.distance.flatMap { format.pace($0 / run.time) }
    }
}
