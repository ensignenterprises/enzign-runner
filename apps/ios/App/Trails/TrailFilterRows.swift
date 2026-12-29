import RunnerCore
import SwiftUI

/// What to look for: how hard, how long, how much climb, and only what is on
/// the phone.
struct TrailFilterRows: View {
    @Binding var filter: TrailFilter
    @Binding var showsSaved: Bool
    let format: RunFormat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TrailLevelRow(filter: $filter)
            ChipRow(choices: TrailFilter.Length.allCases, chosen: $filter.lengths, icon: { _ in "route" }) { length in
                text(length.range(in: filter.units)) { "\(Int(($0 / format.units.length).rounded())) \(format.units.symbol)" }
            }
            ChipRow(choices: TrailFilter.Climb.allCases, chosen: $filter.climbs, icon: { _ in "mountain" }) { climb in
                text(climb.range(in: filter.units)) { format.height($0) }
            }
            Button { showsSaved.toggle() } label: { Chip(icon: "download", text: "Downloaded", isOn: showsSaved) }
                .buttonStyle(.plain)
                .accessibilityAddTraits(showsSaved ? .isSelected : [])
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func text(_ range: Range<Double>, _ number: (Double) -> String) -> String {
        if range.lowerBound == 0 { return "<\(number(range.upperBound))" }
        if range.upperBound == .infinity { return ">\(number(range.lowerBound))" }
        // Its neighbors have the unit, and three with it are too wide for a phone.
        return [range.lowerBound, range.upperBound].map { number($0).split(separator: " ").first ?? "" }.joined(separator: "–")
    }
}

struct TrailLevelRow: View {
    @Binding var filter: TrailFilter

    var body: some View { ChipRow(choices: Trail.Level.allCases, chosen: $filter.levels, icon: \.icon, tint: Theme.level, text: \.name) }
}

/// Any number of them can be on. None means that it doesn't matter.
private struct ChipRow<Choice: Hashable>: View {
    let choices: [Choice]
    @Binding var chosen: Set<Choice>
    let icon: (Choice) -> String
    var tint: ((Choice) -> Color)?
    let text: (Choice) -> String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { chips }
            VStack(alignment: .leading, spacing: 8) { chips }
        }
    }

    private var chips: some View {
        ForEach(choices, id: \.self) { choice in
            let isOn = chosen.contains(choice)
            Button {
                chosen.formSymmetricDifference([choice])
            } label: {
                Chip(icon: icon(choice), text: text(choice), isOn: isOn, tint: tint?(choice)).fixedSize()
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

struct TrailFilterSheet: View {
    @Binding var filter: TrailFilter
    @Binding var showsSaved: Bool
    let format: RunFormat

    var body: some View {
        ScrollView {
            TrailFilterRows(filter: $filter, showsSaved: $showsSaved, format: format).padding(20).padding(.top, 12)
        }
        .background(Theme.paper)
        .presentationDetents([.height(300), .large])
        .presentationDragIndicator(.visible)
    }
}
