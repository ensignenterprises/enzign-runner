import RunnerCore
import SwiftUI

/// What all runs or all hikes add up to: a period, their map, the records, and for
/// runs the weekly goal.
struct HomeSummary: View {
    let model: HistoryModel
    let format: RunFormat
    let activity: Activity
    @Binding var period: Period
    @State private var isSettingGoal = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let own = model.history.only(activity)
        let totals = PeriodTotals(period, of: own.runs, now: model.now)
        VStack(alignment: .leading, spacing: 16) {
            header(totals)
            PeriodBars(period: period, bars: totals.bars, current: totals.current(at: model.now), format: format)
            PeriodFigures(activity: activity, count: totals.count, climb: own.climb(in: totals.span), time: totals.time, format: format)
            HStack(spacing: 8) {
                Group {
                    if activity == .run { goal(PeriodTotals(.week, of: own.runs, now: model.now)) } else { Color.clear.frame(height: 0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // Hikes have theirs next to the search.
                if activity == .run { SettingsButton() }
                NavigationLink(value: Page.visits(activity)) { SquareIcon(icon: "map") }
                    .buttonStyle(.plain)
                    .accessibilityLabel(activity == .hike ? "Hike map" : "Run map")
            }
            RecordStrip(model: model, activity: activity, format: format)
        }
        // Until the runs are listed, every number here would be a wrong zero.
        .opacity(model.history.all.isEmpty ? 0 : 1)
        .sheet(isPresented: $isSettingGoal) {
            GoalSheet(goal: model.choices.goal?.meters, format: format) { meters in
                model.setGoal(meters: meters)
            }
        }
    }

    // MARK: The period

    private func header(_ totals: PeriodTotals) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 0) {
                // Everything together has no recap, so that opens the year.
                NavigationLink(value: Page.recap(period == .all ? .year : period, activity)) {
                    BigDistance(meters: totals.meters, format: format, sum: period.spoken).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the recap")
                .accessibilityIdentifier("recap")
                change(totals.change)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Few people hike more than once a week.
            PeriodSwitch(choices: activity == .hike ? [.month, .year, .all] : Period.allCases, period: $period)
        }
    }

    /// Against the same point of the period before. Keeps its place while
    /// there is nothing to compare with, so the bars don't jump.
    private func change(_ meters: Double?) -> some View {
        let change = meters ?? 0
        return Figure(
            icon: format.trendIcon(change),
            label: "\(change < 0 ? "Less" : "More") than by this point of the \(period.name.lowercased()) before",
            value: format.total(abs(change))
        )
        .font(.subheadline)
        .foregroundStyle(Theme.muted)
        .opacity(meters == nil ? 0 : 1)
    }

    // MARK: The goal

    /// A goal of zero is the same as none.
    @ViewBuilder private func goal(_ week: PeriodTotals) -> some View {
        if let goal = model.choices.goal, goal.meters > 0 {
            let streak = model.streak
            let progress = "\(format.total(week.meters ?? 0)) of \(format.goal(goal.meters))"
            Button { isSettingGoal = true } label: {
                VStack(spacing: 8) {
                    Meter(share: (week.meters ?? 0) / goal.meters)
                    HStack {
                        Figure(icon: "target", label: "Weekly goal", value: format.goal(goal.meters))
                        Spacer(minLength: 8)
                        if streak > 0 {
                            Figure(icon: "calendar-check", label: "Weeks in a row", value: "\(streak)")
                        }
                    }
                    .font(.subheadline)
                }
                .foregroundStyle(Theme.ink)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Weekly goal")
            .accessibilityValue(streak > 0 ? "\(progress), weeks in a row: \(streak)" : progress)
        } else {
            IconToggle(icon: "target", label: "Set a weekly goal", isOn: false) { isSettingGoal = true }
        }
    }
}
