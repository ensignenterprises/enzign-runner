import RunnerCore
import RunnerHealth
import SwiftUI

struct ActivityView: View {
    let model: ActivityModel
    @Environment(\.scenePhase) private var scenePhase
    private let format = RunFormat.current

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.paper)
                .navigationDestination(for: HealthRun.self) { RunView(run: $0, source: model.source) }
        }
        .tint(Theme.ink)
        .task(id: scenePhase) {
            if scenePhase == .active { await model.refresh() }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView()
        case .needsAccess:
            EmptyStateView(icon: "heart-pulse", action: "Connect Health") { Task { await model.allowAccess() } }
        case .failed:
            EmptyStateView(icon: "rotate-cw", action: "Try again") { Task { await model.refresh() } }
        case .ready where model.runs.isEmpty:
            // Health never says whether access was refused, so offer the place to check.
            EmptyStateView(icon: "footprints", action: "Open Health", text: "No runs or hikes") {
                if let url = URL(string: "x-apple-health://") { UIApplication.shared.open(url) }
            }
        case .ready:
            list
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                WeekView(days: model.week(), format: format)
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
    let days: [ActivityModel.Day]
    let format: RunFormat

    var body: some View {
        let known = days.compactMap(\.meters)
        // Runs without a distance don't make the week zero.
        let sum = known.reduce(0, +)
        let total = sum == 0 && known.count < days.count ? nil : sum
        let longest = max(known.max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 20) {
            BigDistance(meters: total, format: format)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(days) { day in
                    UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                        .fill(Calendar.current.isDateInToday(day.id) ? Theme.ink : Theme.lineStrong)
                        .frame(height: max(2, 72 * (day.meters ?? 0) / longest))
                }
            }
            .frame(height: 72, alignment: .bottom)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week: \(total.map(format.distance) ?? "no distance")")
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
