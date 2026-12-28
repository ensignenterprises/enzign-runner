import RunnerCore
import SwiftUI

/// What all hikes add up to, and the hikes of the chosen period.
struct PastHikesView: View {
    let trails: TrailsModel
    let hikes: HikesModel
    let history: HistoryModel
    let activity: ActivityModel
    /// Nil until one is tapped.
    @State private var chosen: Period?
    private let format = RunFormat.current

    var body: some View {
        let all = history.history.only(.hike).runs
        // In January, this year would be empty.
        let hasThisYear = all.contains { Calendar.current.isDate($0.startedAt, equalTo: history.now, toGranularity: .year) }
        let period = chosen ?? (hasThisYear ? .year : .all)
        let span = PeriodTotals(period, of: all, now: history.now).span
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HomeSummary(
                    model: history, format: format, activity: .hike, period: Binding { period } set: { chosen = $0 }
                )
                .padding(.bottom, 12)
                ForEach(all.filter { span.start <= $0.startedAt && $0.startedAt < span.end }) { row($0) }
                if !hikes.trails.isEmpty { MapCredit().frame(maxWidth: .infinity).padding(.top, 12) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ hike: HealthRun) -> some View {
        let trail = hikes.trails[hike.id]
        return NavigationLink(value: hike.page(trail)) {
            HikeRow(
                hike: hike, trail: trail, saved: trail.flatMap { trails.saved($0.id) }, outline: activity.outlines[hike.id], format: format
            )
        }
        .buttonStyle(.plain)
        .task { await activity.appeared(hike) }
    }
}
