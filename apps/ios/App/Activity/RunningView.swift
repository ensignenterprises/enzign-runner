import RunnerCore
import SwiftUI

/// The newest run, what all runs add up to, and the list. Hikes have a page of
/// their own.
struct RunningView: View {
    let model: ActivityModel
    let history: HistoryModel
    let friends: FriendsModel
    @Binding var period: Period
    private let format = RunFormat.current

    var body: some View {
        switch model.state {
        case .loading:
            ProgressView()
        case .needsAccess:
            EmptyStateView(icon: "heart-pulse", action: "Connect Health", isMain: false) {
                Task {
                    await model.allowAccess()
                    history.refresh()
                }
            }
        case .failed:
            EmptyStateView(icon: "rotate-cw", action: "Try again", isMain: false) { Task { await refresh() } }
        case .ready:
            let runs = model.runs.filter { $0.activity == .run }
            if let newest = runs.first {
                list(newest, before: runs.dropFirst())
            } else {
                // Health never says whether access was refused, so offer the place to check.
                EmptyStateView(icon: Activity.run.icon, action: "Open Health", text: "No runs", isMain: false) {
                    if let url = URL(string: "x-apple-health://") { UIApplication.shared.open(url) }
                }
            }
        }
    }

    private func list(_ newest: HealthRun, before older: ArraySlice<HealthRun>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                NavigationLink(value: Page.run(newest)) {
                    NewestRun(
                        run: newest, outline: model.outlines[newest.id], finding: history.findings(of: newest).first,
                        format: format
                    )
                }
                .buttonStyle(.plain)
                .task(id: newest.id) { await model.appeared(newest) }
                if !friends.book.outings.isEmpty { FriendsRow(people: friends.book.people) }
                HomeSummary(model: history, format: format, activity: .run, period: $period)
                LazyVStack(spacing: 0) {
                    ForEach(older) { run in
                        NavigationLink(value: Page.run(run)) {
                            RunRow(run: run, outline: model.outlines[run.id], format: format)
                        }
                        .buttonStyle(.plain)
                        .task { await model.appeared(run) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .refreshable { await refresh() }
    }

    private func refresh() async {
        history.refresh()
        await model.refresh()
    }
}

/// The run on top, larger than the rows below it.
private struct NewestRun: View {
    let run: HealthRun
    let outline: RouteShape?
    /// The best thing that stands out about it.
    let finding: Finding?
    let format: RunFormat

    var body: some View {
        HStack(spacing: 12) {
            RunOutline(run: run, outline: outline).foregroundStyle(Theme.route).frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                RunDistance(run: run, format: format)
                Text(format.duration(run.time))
                Text(run.startedAt, format: Theme.date).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            if let finding { Figure(icon: finding.icon, label: finding.name, value: finding.text(format)) }
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .padding(12)
        .background(Theme.surface, in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(run.spoken(format))
        .accessibilityValue(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("run")
    }

    private var spoken: String {
        let time = format.spokenDuration(run.time)
        return finding.map { "\(time), \($0.name.lowercased()): \($0.spoken(format))" } ?? time
    }
}

struct RunRow: View {
    let run: HealthRun
    let outline: RouteShape?
    let format: RunFormat
    var date = Theme.date

    var body: some View {
        HStack(spacing: 12) {
            RunOutline(run: run, outline: outline).foregroundStyle(Theme.route).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                RunDistance(run: run, format: format)
                Text(run.startedAt, format: date).foregroundStyle(Theme.muted)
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
        .accessibilityLabel(run.spoken(format, date: date))
        .accessibilityValue(format.spokenDuration(run.time))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("run")
    }

    /// A hike's time includes rests here, so its pace would be wrong.
    private var pace: String? {
        guard run.activity == .run, run.time > 0 else { return nil }
        return run.distance.flatMap { format.pace($0 / run.time) }
    }
}

private struct RunOutline: View {
    let run: HealthRun
    /// Nil until it is loaded, and for a run without a route.
    let outline: RouteShape?

    var body: some View {
        if let outline { RouteView(shape: outline) } else { Icon(run.activity.icon, size: 24) }
    }
}

private struct RunDistance: View {
    let run: HealthRun
    let format: RunFormat

    var body: some View {
        HStack(spacing: 6) {
            Text(run.distance.map(format.distance) ?? "–").font(Theme.serif(.title3))
            if run.activity == .hike { Icon("footprints", size: 16).foregroundStyle(Theme.muted) }
        }
    }
}

extension HealthRun {
    fileprivate func spoken(_ format: RunFormat, date: Date.FormatStyle = Theme.date) -> Text {
        Text("\(activity == .hike ? "Hike" : "Run"), \(distance.map(format.distance) ?? ""), \(startedAt, format: date)")
    }
}
