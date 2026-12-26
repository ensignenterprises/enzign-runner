import RunnerCore
import SwiftUI

/// What opens on top of the first screen.
enum Page: Hashable {
    /// The effort is the part of the run to light up. A map that hides starts
    /// and finishes opens the run without them too.
    case run(HealthRun, effort: BestEffort? = nil, hidesEnds: Bool = false)
    case records
    case place(PlaceID, hidesEnds: Bool)
    /// It opens on the current week, month or year.
    case recap(Period)
}

private enum RootTab { case activity, map }

struct RootView: View {
    let activity: ActivityModel
    let history: HistoryModel
    let record: RecordModel
    @State private var tab = RootTab.activity
    @State private var map = MapModel()
    @State private var path: [Page] = []
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $path) {
            tabs
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom) { BottomBar(tab: $tab, progress: history.progress) { record.open() } }
                .background(Theme.paper)
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .run(let run, let effort, let hidesEnds):
                        RunView(run: run, source: activity.source, history: history, effort: effort, hidesEnds: hidesEnds)
                    case .records:
                        RecordsView(model: history)
                    case .place(let id, let hidesEnds):
                        PlaceView(id: id, history: history, source: activity.source, hidesEnds: hidesEnds)
                    case .recap(let period):
                        RecapView(period, history: history, source: activity.source)
                    }
                }
        }
        .tint(Theme.ink)
        .task(id: scenePhase) {
            if scenePhase == .background { history.pause() }
            // During a run the list is out of sight, and reading it costs battery.
            guard scenePhase == .active, !record.isOpen else { return }
            history.refresh()
            await activity.refresh()
            let before = activity.runs
            await record.wake()
            await activity.refresh()
            // A run that just moved to Health has a new id.
            if activity.runs != before, !record.isOpen { history.refresh() }
        }
        .onChange(of: record.isOpen) { _, isOpen in
            if isOpen { history.pause() } else { history.refresh() }
        }
        .fullScreenCover(isPresented: .constant(record.isOpen)) {
            RecordView(model: record)
        }
        .onChange(of: record.finished) { _, id in
            guard let id else { return }
            Task {
                await activity.refresh()
                if let run = activity.run(recordedAs: id) { path = [.run(run)] }
            }
        }
    }

    private var tabs: some View {
        ZStack {
            // Stays, so it keeps its place in the list.
            ActivityView(model: activity, history: history)
                .opacity(tab == .activity ? 1 : 0)
                // Hiding alone leaves the parts that describe themselves to
                // VoiceOver as one element, such as the bars.
                .accessibilityElement(children: tab == .activity ? .contain : .ignore)
                .accessibilityHidden(tab != .activity)
            // Apple sees which area a map shows, so it loads only when it's open.
            if tab == .map { VisitsView(model: map, history: history, activity: activity) }
        }
    }
}

/// Stays below the first screen. Opened pages cover it.
private struct BottomBar: View {
    @Binding var tab: RootTab
    /// Nil when no runs are being read.
    let progress: RunHistory.Progress?
    let openRecord: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if let progress { ReadingProgress(progress: progress) }
            HStack(spacing: 0) {
                button(.activity, icon: "history", label: "Activity")
                Button(action: openRecord) { GoldCircle(icon: "play", size: 60) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Record")
                button(.map, icon: "map", label: "Map")
            }
            // Larger icons would leave their buttons.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.paper)
    }

    private func button(_ choice: RootTab, icon: String, label: String) -> some View {
        let isOn = tab == choice
        return Button { tab = choice } label: {
            Icon(icon, size: 24)
                .foregroundStyle(isOn ? Theme.ink : Theme.muted)
                .frame(width: 60, height: 60)
                .background(isOn ? Theme.surface : .clear, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// How many runs are in the totals, records and map so far.
private struct ReadingProgress: View {
    let progress: RunHistory.Progress

    var body: some View {
        HStack(spacing: 12) {
            Meter(share: Double(progress.done) / Double(max(progress.total, 1)))
            Text(verbatim: "\(progress.done) / \(progress.total)")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading runs: \(progress.done) of \(progress.total)")
    }
}
