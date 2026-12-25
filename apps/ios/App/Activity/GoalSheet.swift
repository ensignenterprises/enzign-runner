import RunnerCore
import SwiftUI

/// Changes the weekly goal. Zero turns it off.
struct GoalSheet: View {
    let format: RunFormat
    let save: (_ meters: Double) -> Void
    private let current: Int?
    /// Whole miles or kilometers.
    @State private var amount: Int
    @Environment(\.dismiss) private var dismiss

    init(goal: Double?, format: RunFormat, save: @escaping (_ meters: Double) -> Void) {
        self.format = format
        self.save = save
        current = goal.map { Int(($0 / format.units.length).rounded()) }
        _amount = State(initialValue: current ?? 10)
    }

    var body: some View {
        VStack(spacing: 32) {
            HStack(spacing: 12) {
                step("minus", label: "Less", to: amount - 1)
                number.frame(maxWidth: .infinity)
                step("plus", label: "More", to: amount + 1)
            }
            Button {
                // Without a change, rounding to whole miles must not move a goal in kilometers.
                if amount != current { save(Double(amount) * format.units.length) }
                dismiss()
            } label: { GoldCircle(icon: "check", size: 72) }
                .buttonStyle(.plain)
                .accessibilityLabel("Save")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(Theme.ink)
        .presentationBackground(Theme.paper)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private var number: some View {
        VStack(spacing: 0) {
            Text("\(amount)")
                .font(.system(size: 84, weight: .medium, design: .serif))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            HStack(spacing: 6) {
                Icon("target", size: 16)
                Text(format.units.symbol)
            }
            .foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Weekly goal")
        .accessibilityValue("\(amount) \(format.units.rawValue)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(amount + 1)
            case .decrement: set(amount - 1)
            @unknown default: break
            }
        }
    }

    private func step(_ icon: String, label: String, to next: Int) -> some View {
        Button { set(next) } label: { SideCircle(icon: icon) }
            .buttonStyle(.plain)
            .buttonRepeatBehavior(.enabled)
            .accessibilityLabel(label)
    }

    private func set(_ next: Int) { amount = min(max(next, 0), 500) }
}
