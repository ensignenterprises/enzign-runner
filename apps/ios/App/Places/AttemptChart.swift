import RunnerCore
import SwiftUI

/// A dot for every attempt over time. A ring is the best one, and the bright
/// dot the latest.
struct AttemptChart: View {
    let place: MyPlace
    let format: RunFormat
    @State private var value = AttemptDots.Value.time

    private var attempts: Attempts { place.attempts }

    var body: some View {
        let hasHeart = AttemptDots(attempts, by: .heartRate) != nil
        // A single attempt shows nothing over time.
        if let dots = AttemptDots(attempts, by: hasHeart ? value : .time) {
            VStack(alignment: .leading, spacing: 12) {
                if hasHeart {
                    HStack(spacing: 8) {
                        IconToggle(icon: "clock", label: "Time", isOn: value == .time) { value = .time }
                        IconToggle(icon: "heart-pulse", label: "Heart rate", isOn: value == .heartRate) { value = .heartRate }
                    }
                }
                chart(dots)
            }
        }
    }

    private func chart(_ dots: AttemptDots) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 4) {
                GeometryReader { area in plot(dots, in: area.size) }.frame(height: Self.height)
                HStack {
                    Text(dots.from.label)
                    Spacer(minLength: 8)
                    Text(dots.to.label)
                }
            }
            VStack(alignment: .trailing) {
                Text(text(dots.top, dots.value))
                Spacer(minLength: 0)
                Text(text(dots.bottom, dots.value))
            }
            .frame(height: Self.height)
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(Theme.muted)
        // Larger labels would cover each other.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dots.value == .time ? "Time of every attempt" : "Heart rate of every attempt")
        .accessibilityValue(spoken(dots))
    }

    private func plot(_ dots: AttemptDots, in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            if let usual = dots.usual {
                Theme.line.frame(height: 1).offset(y: Self.edge + CGFloat(usual) * (size.height - 2 * Self.edge))
            }
            Path { path in
                for dot in dots.dots {
                    let middle = position(of: dot, in: size)
                    path.addEllipse(in: CGRect(x: middle.x - 4, y: middle.y - 4, width: 8, height: 8))
                }
            }
            .fill(Theme.lineStrong)
            ForEach(dots.dots.filter { $0.id == attempts.best.run || $0.id == attempts.latest.run }) { dot in
                let middle = position(of: dot, in: size)
                Circle()
                    .fill(dot.id == attempts.latest.run ? Theme.ink : Theme.paper)
                    .overlay { Circle().stroke(Theme.ink, lineWidth: 2) }
                    .frame(width: 12, height: 12)
                    .offset(x: middle.x - 6, y: middle.y - 6)
            }
        }
    }

    private static let height: CGFloat = 96
    /// Room for half a dot.
    private static let edge: CGFloat = 7

    private func position(of dot: AttemptDots.Dot, in size: CGSize) -> CGPoint {
        CGPoint(
            x: Self.edge + CGFloat(dot.x) * (size.width - 2 * Self.edge),
            y: Self.edge + CGFloat(dot.y) * (size.height - 2 * Self.edge)
        )
    }

    private func text(_ number: Double, _ value: AttemptDots.Value) -> String {
        value == .time ? place.time(number, format) : format.heartRate(number)
    }

    private func spoken(_ dots: AttemptDots) -> String {
        let ends = [dots.top, dots.bottom].map { dots.value == .time ? place.spokenTime($0, format) : format.heartRate($0) }
        return "\(dots.dots.count) from \(dots.from.label) to \(dots.to.label), between \(ends[0]) and \(ends[1])"
    }
}
