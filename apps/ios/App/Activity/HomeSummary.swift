import RunnerCore
import SwiftUI

/// What all runs add up to: a period, the weekly goal and the records.
struct HomeSummary: View {
    let model: HistoryModel
    let format: RunFormat
    @State private var period = Period.week
    @State private var isSettingGoal = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let week = sums(.week), totals = period == .week ? week : sums(period)
        VStack(alignment: .leading, spacing: 16) {
            header(totals)
            PeriodBars(period: period, totals: totals, now: model.now, format: format)
            figures(totals)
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
                BigDistance(meters: totals.meters, format: format, sum: period.spoken)
                change(totals.change)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 4) {
                ForEach(Period.allCases, id: \.self) { choice in periodButton(choice) }
            }
        }
    }

    private func periodButton(_ choice: Period) -> some View {
        let isOn = choice == period
        return Button { period = choice } label: {
            Text(choice.letter)
                .foregroundStyle(isOn ? Theme.ink : Theme.muted)
                .frame(minWidth: 40, minHeight: 44)
                .background(isOn ? Theme.surface : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// Against the same point of the period before. Keeps its place while
    /// there is nothing to compare with, so the bars don't jump.
    private func change(_ meters: Double?) -> some View {
        let change = meters ?? 0, isEven = abs(change) < format.units.length / 20
        return Figure(
            icon: isEven ? "move-right" : change > 0 ? "trending-up" : "trending-down",
            label: "\(change < 0 ? "Less" : "More") than by this point of the \(period.name.lowercased()) before",
            value: format.total(abs(change))
        )
        .font(.subheadline)
        .foregroundStyle(Theme.muted)
        .opacity(meters == nil ? 0 : 1)
    }

    private func figures(_ totals: PeriodTotals) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Figure(icon: "hash", label: "Runs and hikes", value: "\(totals.count)")
                .frame(maxWidth: .infinity, alignment: .leading)
            if let climb = model.history.climb(in: totals.span) {
                Figure(icon: "mountain", label: "Climbed", value: format.height(climb))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Figure(icon: "clock", label: "Time", value: format.totalDuration(totals.time))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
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

private struct PeriodBars: View {
    let period: Period
    let totals: PeriodTotals
    let now: Date
    let format: RunFormat

    var body: some View {
        let longest = max(totals.bars.compactMap(\.meters).max() ?? 0, 1)
        let current = totals.bars.last { $0.id <= now }?.id
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(totals.bars) { bar in
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                    .fill(bar.id == current ? Theme.ink : Theme.lineStrong)
                    // A single year would be one huge block.
                    .frame(maxWidth: 64)
                    .frame(height: max(2, 84 * (bar.meters ?? 0) / longest))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 84, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Distance over time")
        .accessibilityValue(spoken)
    }

    private var spoken: String {
        totals.bars.compactMap { bar in
            guard let meters = bar.meters, meters > 0 else { return nil }
            return "\(bar.id.formatted(period.barName)) \(format.total(meters))"
        }.joined(separator: ", ")
    }
}

/// Up to four records. The longer ones say more about a runner.
private struct RecordStrip: View {
    let model: HistoryModel
    let format: RunFormat
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let shown = model.records.distances.suffix(4).compactMap { model.records.best($0, count: 1).first }
        // After rejecting every record, this is still the way to get them back.
        if !shown.isEmpty || !model.rejected.isEmpty {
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

extension Period {
    fileprivate var letter: String { String(name.prefix(1)) }

    fileprivate var name: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All"
        }
    }

    fileprivate var spoken: String { self == .all ? "Everything" : "This \(name.lowercased())" }

    /// What tells one bar from the next.
    fileprivate var barName: Date.FormatStyle {
        switch self {
        case .week: Date.FormatStyle().weekday(.wide)
        case .month: Date.FormatStyle().month(.wide).day()
        case .year: Date.FormatStyle().month(.wide)
        case .all: Date.FormatStyle().year()
        }
    }
}
