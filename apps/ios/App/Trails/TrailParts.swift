import RunnerCore
import SwiftUI

extension Trail.Level {
    /// The shapes of trail signs, so nothing depends on color.
    var icon: String {
        switch self {
        case .easy: "circle"
        case .moderate: "square"
        case .hard: "diamond"
        }
    }

    var name: String {
        switch self {
        case .easy: "Easy"
        case .moderate: "Moderate"
        case .hard: "Hard"
        }
    }
}

/// Length, climb and time, all worked out from a map.
struct TrailFigures: View {
    let trail: Trail
    let format: RunFormat

    var body: some View {
        // Three of them are too wide for the largest text.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { figures }
            VStack(alignment: .leading, spacing: 4) { figures }
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(format.spokenTrail(trail))
    }

    @ViewBuilder private var figures: some View {
        Figure(icon: trail.isLoop ? "refresh-cw" : "route", label: "Length", value: format.trailDistance(trail.distance)).fixedSize()
        if let climb = trail.climb {
            Figure(icon: "mountain", label: "Climb", value: format.trailClimb(climb)).fixedSize()
        }
        Figure(icon: "clock", label: "Time", value: format.trailTime(trail.walkingTime)).fixedSize()
    }
}

/// One trail in the list below the map. It never loads a map.
struct TrailRow: View {
    let found: TrailList.Found
    let isSaved: Bool
    let format: RunFormat

    var body: some View {
        let trail = found.trail
        HStack(alignment: .top, spacing: 12) {
            Icon(trail.level?.icon ?? "signpost", size: 20)
                .foregroundStyle(Theme.muted)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 12) {
                    Text(trail.name).font(Theme.serif(.title3)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let away = found.away { Figure(icon: "navigation", label: "Away", value: format.total(away)).fixedSize() }
                }
                HStack(spacing: 12) {
                    if let area = trail.area { Text(area).foregroundStyle(Theme.muted).lineLimit(1) }
                    Spacer(minLength: 0)
                    if isSaved { Icon("download", size: 16) }
                }
                TrailFigures(trail: trail, format: format)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(trail.name)
        .accessibilityValue(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("trail")
    }

    private var spoken: String {
        let trail = found.trail
        return [
            trail.area, trail.level?.name, format.spokenTrail(trail), found.away.map { "\(format.total($0)) away" },
            isSaved ? "saved offline" : nil,
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The height along a trail, with the heights of its ends and its top. All of
/// it is read from a map.
struct TrailProfile: View {
    let heights: [Double]
    let format: RunFormat

    var body: some View {
        if heights.count > 1, let low = heights.min(), let high = heights.max(), let first = heights.first, let last = heights.last {
            VStack(spacing: 6) {
                GeometryReader { area in
                    let line = path(in: area.size, low: low, high: high)
                    Path { path in
                        path.addPath(line)
                        path.addLine(to: CGPoint(x: area.size.width, y: area.size.height))
                        path.addLine(to: CGPoint(x: 0, y: area.size.height))
                    }
                    .fill(Theme.lineStrong.opacity(0.22))
                    line.stroke(Theme.lineStrong, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                .frame(height: 90)
                HStack {
                    Text(format.trailClimb(first))
                    Spacer()
                    // The same as an end on a trail that only goes up.
                    if high - max(first, last) > 10 {
                        Text(format.trailClimb(high))
                        Spacer()
                    }
                    Text(format.trailClimb(last))
                }
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Elevation")
            .accessibilityValue("From about \(format.height(first)) to \(format.height(last)), highest \(format.height(high))")
        }
    }

    private func path(in size: CGSize, low: Double, high: Double) -> Path {
        // A flat trail stays flat instead of showing every bump.
        let range = max(high - low, 30)
        return Path { path in
            path.addLines(heights.enumerated().map { index, height in
                CGPoint(
                    x: size.width * Double(index) / Double(heights.count - 1), y: 2 + (size.height - 4) * (1 - (height - low) / range)
                )
            })
        }
    }
}

/// A square button that fills up while something downloads. Tapping it then stops.
struct DownloadButton: View {
    /// Nil when nothing is on its way.
    let share: Double?
    var isDone = false
    let label: String
    let doneLabel: String
    let start: () -> Void
    let stop: () -> Void
    /// Asked for once it is there.
    var remove: () -> Void = {}

    var body: some View {
        if let share {
            Button(action: stop) {
                ZStack {
                    Circle().stroke(Theme.line, lineWidth: 2.5)
                    Circle().trim(from: 0, to: max(0.04, share)).stroke(Theme.ink, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Icon("x", size: 14).foregroundStyle(Theme.ink)
                }
                .frame(width: 28, height: 28)
                .frame(width: 44, height: 44)
                .background(Theme.paper, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop download")
            .accessibilityValue("\(Int(share * 100))%")
        } else {
            MapToggle(icon: "download", label: isDone ? doneLabel : label, isOn: isDone, action: isDone ? remove : start)
        }
    }
}
