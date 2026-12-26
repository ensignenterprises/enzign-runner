import RunnerCore
import SwiftUI

/// What all runs add up to: a period, the weekly goal and the records.
struct HomeSummary: View {
    let model: HistoryModel
    let format: RunFormat
    @Binding var period: Period
    @State private var isSettingGoal = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let week = sums(.week), totals = period == .week ? week : sums(period)
        VStack(alignment: .leading, spacing: 16) {
            header(totals)
            PeriodBars(period: period, bars: totals.bars, current: totals.current(at: model.now), format: format)
            PeriodFigures(count: totals.count, climb: model.history.climb(in: totals.span), time: totals.time, format: format)
            goal(week)
            RecordStrip(model: model, format: format)
        }
        // Until the runs are listed, every number here would be a wrong zero.
        .opacity(model.history.all.isEmpty ? 0 : 1)
        .sheet(isPresented: $isSettingGoal) {
            GoalSheet(goal: model.choices.goal?.meters, format: format) { meters in
                model.setGoal(meters: meters)
            }
        }
    }

    private func sums(_ period: Period) -> PeriodTotals { PeriodTotals(period, of: model.history.runs, now: model.now) }

    // MARK: The period

    private func header(_ totals: PeriodTotals) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            VStack(alignment: .leading, spacing: 0) {
                // Everything together has no recap, so that opens the year.
                NavigationLink(value: Page.recap(period == .all ? .year : period)) {
                    BigDistance(meters: totals.meters, format: format, sum: period.spoken).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the recap")
                .accessibilityIdentifier("recap")
                change(totals.change)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            PeriodSwitch(choices: Period.allCases, period: $period)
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

/// Up to four records. The longer ones say more about a runner. Someone who only
/// hikes sees those of their hikes.
private struct RecordStrip: View {
    let model: HistoryModel
    let format: RunFormat
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let hasRuns = model.history.runs.contains { $0.activity == .run }
        let records = hasRuns ? model.records : model.hikeRecords
        let shown = records.distances.filter { BestEffort.mainDistances.contains($0) }.suffix(4)
            .compactMap { records.best($0, count: 1).first }
        // Without any, this is still the way to the longest and highest, and to
        // bring back rejected ones.
        if !model.history.summaries.isEmpty {
            NavigationLink(value: Page.records) {
                Group {
                    if shown.isEmpty { Icon("medal").foregroundStyle(Theme.muted) } else { grid(shown) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.vertical, 8)
                .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Records")
            .accessibilityValue(shown.map(spoken).joined(separator: ", "))
        }
    }

    private func grid(_ shown: [Records.Record]) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 8, alignment: .leading), count: textSize.isAccessibilitySize ? 2 : 4
        )
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(shown, id: \.effort.distance) { record in
                VStack(alignment: .leading, spacing: 2) {
                    Text(format.recordDistance(record.effort.distance)).font(.footnote).foregroundStyle(Theme.muted)
                    Text(format.recordTime(record.effort, isRace: isRace(record)))
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
    }

    private func isRace(_ record: Records.Record) -> Bool {
        model.history.run(record.run).map { model.isRace($0, over: record.effort.distance) } ?? false
    }

    private func spoken(_ record: Records.Record) -> String {
        "\(format.recordDistance(record.effort.distance)) \(format.spokenRecordTime(record.effort, isRace: isRace(record)))"
    }
}
