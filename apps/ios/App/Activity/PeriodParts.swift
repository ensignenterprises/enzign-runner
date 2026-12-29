import RunnerCore
import SwiftUI

/// A letter for each period to choose from.
struct PeriodSwitch: View {
    let choices: [Period]
    @Binding var period: Period

    var body: some View {
        HStack(spacing: 4) {
            ForEach(choices, id: \.self) { choice in button(choice) }
        }
    }

    private func button(_ choice: Period) -> some View {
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
}

struct PeriodBars: View {
    let period: Period
    let bars: [PeriodTotals.Bar]
    /// The bar to light up. Nil lights all of them.
    let current: Date?
    let format: RunFormat
    var height: CGFloat = 84

    var body: some View {
        let longest = max(bars.compactMap(\.meters).max() ?? 0, 1)
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(bars) { bar in
                UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4)
                    .fill(current == nil || bar.id == current ? Theme.route : Theme.lineStrong)
                    // A single year would be one huge block.
                    .frame(maxWidth: 64)
                    .frame(height: max(2, height * CGFloat((bar.meters ?? 0) / longest)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Distance over time")
        .accessibilityValue(spoken)
    }

    private var spoken: String {
        bars.compactMap { bar in
            guard let meters = bar.meters, meters > 0 else { return nil }
            return "\(bar.id.formatted(period.barName)) \(format.total(meters))"
        }.joined(separator: ", ")
    }
}

/// How often, how high and how long.
struct PeriodFigures: View {
    /// Nil for runs and hikes together.
    let activity: Activity?
    let count: Int
    /// Nil when it isn't known.
    let climb: Double?
    let time: Double
    let format: RunFormat
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Figure(icon: "hash", label: activity.map { $0 == .hike ? "Hikes" : "Runs" } ?? "Runs and hikes", value: "\(count)")
                .frame(maxWidth: .infinity, alignment: .leading)
            if let climb {
                Figure(icon: "mountain", label: "Climbed", value: format.height(climb))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Figure(icon: "clock", label: "Time", value: format.totalDuration(time))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
    }
}

extension RunFormat {
    /// Whether a distance grew or shrank.
    func trendIcon(_ change: Double) -> String {
        abs(change) < units.length / 20 ? "move-right" : change > 0 ? "trending-up" : "trending-down"
    }
}

extension Period {
    fileprivate var letter: String { String(name.prefix(1)) }

    var name: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All"
        }
    }

    var spoken: String { self == .all ? "Everything" : "This \(name.lowercased())" }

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
