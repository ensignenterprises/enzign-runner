import RunnerCore
import SwiftUI

/// The run in parts, by hill or by mile. Tapping one highlights it on the charts.
struct PartsTable: View {
    let run: RunAnalysis
    let format: RunFormat
    @Binding var selected: Stretch?
    @State private var showsSplits = false
    @Environment(\.dynamicTypeSize) private var textSize

    private struct Part: Identifiable {
        let id: Int
        let icon: String?
        let name: String
        let stretch: Stretch
    }

    var body: some View {
        let isBySplit = showsSplits || run.sections.isEmpty
        let parts = isBySplit ? splits : hills
        if !parts.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if !run.sections.isEmpty {
                    HStack(spacing: 8) {
                        IconToggle(icon: "mountain", label: "Hills", isOn: !isBySplit) { show(splits: false) }
                        IconToggle(icon: "flag", label: format.units == .miles ? "Miles" : "Kilometers", isOn: isBySplit) {
                            show(splits: true)
                        }
                    }
                    .padding(.bottom, 8)
                }
                row(Color.clear.frame(width: 24, height: 20), format.units.symbol, "/\(format.units.symbol)", "bpm", "cal")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)
                    .accessibilityHidden(true)
                ForEach(parts) { part in
                    Button { selected = selected == part.stretch ? nil : part.stretch } label: { label(part) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(description(of: part, isBySplit: isBySplit))
                        .accessibilityAddTraits(selected == part.stretch ? .isSelected : [])
                }
            }
        }
    }

    private var splits: [Part] {
        run.splits(every: format.units.length).map { split in
            Part(id: split.number, icon: nil, name: "\(split.number)", stretch: split.stretch)
        }
    }

    private var hills: [Part] {
        run.sections.enumerated().map { index, section in
            Part(id: index, icon: section.terrain.icon, name: section.terrain.name, stretch: section.stretch)
        }
    }

    private func show(splits: Bool) {
        showsSplits = splits
        selected = nil
    }

    private func label(_ part: Part) -> some View {
        let isOn = selected == part.stretch
        return row(
            Group {
                if let icon = part.icon { Icon(icon, size: 16) } else { Text(part.name) }
            }
            .foregroundStyle(isOn ? Theme.ink : Theme.muted),
            format.distanceNumber(part.stretch.distance),
            format.paceNumber(part.stretch.speed) ?? "–",
            part.stretch.averageHeartRate.map { "\(Int($0.rounded()))" } ?? "–",
            part.stretch.energy.map { "\(Int($0.rounded()))" } ?? "–"
        )
        .foregroundStyle(Theme.ink)
        .padding(.vertical, textSize.isAccessibilitySize ? 12 : 0)
        .frame(minHeight: 44)
        .padding(.horizontal, 8)
        .background(isOn ? Theme.surface : .clear, in: .rect(cornerRadius: 10))
        .padding(.horizontal, -8)
        .contentShape(.rect)
    }

    private func row(_ lead: some View, _ distance: String, _ pace: String, _ bpm: String, _ energy: String) -> some View {
        // Four numbers don't fit on one line in the largest text sizes.
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return HStack(spacing: 8) {
            lead.frame(minWidth: 24, minHeight: 20, alignment: .leading)
            layout {
                HStack(spacing: 8) { cell(distance); cell(pace) }
                HStack(spacing: 8) { cell(bpm); cell(energy) }
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func cell(_ text: String) -> some View {
        Text(text).frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func description(of part: Part, isBySplit: Bool) -> String {
        let name = isBySplit ? "\(format.units == .miles ? "Mile" : "Kilometer") \(part.name)" : part.name
        return [
            name, format.distance(part.stretch.distance), format.pace(part.stretch.speed),
            part.stretch.averageHeartRate.map(format.heartRate), part.stretch.energy.map(format.energy),
        ].compactMap { $0 }.joined(separator: ", ")
    }
}
