import RunnerCore
import SwiftUI

/// The attempts, fastest first. A long press takes a run out of its route.
struct AttemptList: View {
    let place: MyPlace
    let history: HistoryModel
    let hidesEnds: Bool
    let format: RunFormat
    @State private var showsRemoved = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(place.attempts.fastestFirst) { attempt in
                if let run = history.history.run(attempt.run) { row(attempt, of: run) }
            }
            if !place.removed.isEmpty {
                IconToggle(icon: showsRemoved ? "eye" : "eye-off", label: "Runs taken out", isOn: showsRemoved) {
                    showsRemoved.toggle()
                }
                .padding(.vertical, 8)
                if showsRemoved {
                    ForEach(place.removed) { attempt in
                        if let run = history.history.run(attempt.run) { removedRow(attempt, of: run) }
                    }
                }
            }
        }
    }

    private func row(_ attempt: Attempt, of run: HealthRun) -> some View {
        let line = AttemptLine(place: place, attempt: attempt, rank: place.attempts.rank(of: attempt), format: format)
        return NavigationLink(value: Page.run(run, hidesEnds: hidesEnds)) { line }
            .buttonStyle(.plain)
            .accessibilityLabel(line.name)
            .accessibilityValue(line.details)
            .accessibilityIdentifier("attempt")
            .contextMenu {
                // Without any run left, the route would be gone for good.
                if !place.isHill, place.attempts.count > 1 {
                    Button { history.take(run, outOfRoute: true) } label: { Label("Take out", image: "Icons/x") }
                }
            }
    }

    private func removedRow(_ attempt: Attempt, of run: HealthRun) -> some View {
        let line = AttemptLine(place: place, attempt: attempt, rank: nil, format: format)
        return Button { history.take(run, outOfRoute: false) } label: { line.opacity(0.7) }
            .buttonStyle(.plain)
            .accessibilityLabel("Put back \(line.name)")
            .accessibilityValue(line.details)
            .accessibilityIdentifier("removed")
    }
}

private struct AttemptLine: View {
    let place: MyPlace
    let attempt: Attempt
    /// Nil for one that was taken out, which can be put back.
    let rank: Int?
    let format: RunFormat
    @ScaledMetric private var rankWidth: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // One line is too narrow for the largest text.
        let isStacked = textSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 8) {
            Group {
                if let rank { Text(verbatim: "\(rank)") } else { Icon("rotate-ccw", size: 16) }
            }
            .foregroundStyle(Theme.muted)
            .frame(minWidth: rankWidth, alignment: .leading)
            layout {
                Text(attempt.startedAt.label).frame(maxWidth: isStacked ? nil : .infinity, alignment: .leading)
                if !readings.isEmpty {
                    Text(readings.joined(separator: "  ")).font(.footnote).foregroundStyle(Theme.muted)
                }
                Text(place.time(attempt.time, format))
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(Theme.ink)
        .padding(.vertical, isStacked ? 8 : 0)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    private var readings: [String] {
        [attempt.heartRate.map(format.heartRate), attempt.temperature.map(format.temperature)].compactMap { $0 }
    }

    var name: String { attempt.startedAt.label }

    /// Everything but the date, to read aloud.
    var details: String {
        ([rank.map { "Rank \($0)" }, place.spokenTime(attempt.time, format)].compactMap { $0 } + readings).joined(separator: ", ")
    }
}
