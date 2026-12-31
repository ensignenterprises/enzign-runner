import RunnerCore
import SwiftUI

/// A Lucide icon that grows with the text size.
struct Icon: View {
    private let name: String
    @ScaledMetric private var size: CGFloat

    init(_ name: String, size: CGFloat = 20) {
        self.name = name
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Image("Icons/\(name)").resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// A small icon with the number it explains.
struct Figure: View {
    let icon: String
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 6) {
            Icon(icon, size: 16).foregroundStyle(Theme.tint(ofIcon: icon))
            Text(value).lineLimit(1).minimumScaleFactor(0.7)
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
    }
}

/// Something to know before going on, in one short sentence.
struct NoteLine: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Icon(icon).foregroundStyle(Theme.muted)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct BigDistance: View {
    /// Nil shows a dash.
    let meters: Double?
    let format: RunFormat
    /// What several runs add up to, such as "This week". Only read aloud.
    var sum: String?
    var size: CGFloat = 54

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(meters.map(sum == nil ? format.distanceNumber : format.totalNumber) ?? "–")
                .font(.system(size: size, weight: .medium, design: .serif))
                .monospacedDigit()
            Text(format.units.symbol).font(Theme.serif(.title3)).foregroundStyle(Theme.muted)
        }
        .foregroundStyle(Theme.ink)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        guard let sum else { return meters.map(format.distance) ?? "No distance" }
        return "\(sum): \(meters.map(format.total) ?? "no distance")"
    }
}

/// A thin line that fills up.
struct Meter: View {
    /// From 0 to 1. More than that is full.
    let share: Double

    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule().fill(Theme.route).frame(width: area.size.width * CGFloat(min(max(share, 0), 1)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// The look of a square icon button, also for one that opens a page.
struct SquareIcon: View {
    let icon: String
    var isOn = false

    var body: some View {
        Icon(icon)
            // A larger icon would leave its button.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .foregroundStyle(isOn ? Theme.ink : Theme.muted)
            .frame(width: 44, height: 44)
            .background(isOn ? Theme.surface : .clear, in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(isOn ? Theme.lineStrong : Theme.line) }
            .contentShape(.rect)
    }
}

/// A square icon button. On is brighter, with a filled background.
struct IconToggle: View {
    let icon: String
    let label: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { SquareIcon(icon: icon, isOn: isOn) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A square button that can be read on top of any map.
struct MapToggle: View {
    let icon: String
    let label: String
    /// Nil for a button that does something once.
    var isOn: Bool?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon)
                // A larger icon would leave its button.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(isOn == false ? Theme.muted : Theme.ink)
                .frame(width: 44, height: 44)
                .background(isOn == true ? Theme.surface : Theme.paper, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(isOn == true ? Theme.lineStrong : Theme.line) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn == true ? .isSelected : [])
    }
}

/// The look of a small button that says something about a run.
struct Chip: View {
    let icon: String
    let text: String
    var isOn = true
    /// Nil for the color of the text.
    var tint: Color?

    var body: some View {
        HStack(spacing: 8) {
            Icon(icon, size: 16).foregroundStyle(tint ?? (isOn ? Theme.ink : Theme.muted))
            Text(text).monospacedDigit()
        }
        .font(.subheadline)
        .foregroundStyle(isOn ? Theme.ink : Theme.muted)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(isOn ? Theme.surface : .clear, in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(isOn ? Theme.lineStrong : Theme.line) }
    }
}

/// A round button at the right of the bar. iOS 26 puts toolbar buttons in a
/// glass capsule, which cuts off the circle.
struct RoundBarItem<Content: View>: ToolbarContent {
    @ViewBuilder let content: Content

    var body: some ToolbarContent {
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarTrailing) { content }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarTrailing) { content }
        }
    }
}

/// The look of the one main action on a screen.
struct MainCircle: View {
    let icon: String
    var size: CGFloat = 52

    var body: some View {
        Icon(icon)
            .foregroundStyle(Theme.onAccent)
            .frame(width: size, height: size)
            .background(Theme.accent, in: .circle)
    }
}

struct RouteView: View {
    let shape: RouteShape
    var lineWidth: CGFloat = 1.75

    var body: some View {
        GeometryReader { area in
            let side = min(area.size.width, area.size.height)
            let left = (area.size.width - side) / 2, top = (area.size.height - side) / 2
            Path { path in
                for line in shape.lines {
                    path.addLines(line.map { CGPoint(x: left + $0.x * side, y: top + $0.y * side) })
                }
            }
            .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .padding(lineWidth)
        .accessibilityElement()
        .accessibilityLabel("Route")
    }
}

/// One icon, one action, and words only when the icon can't say it.
struct EmptyStateView: View {
    let icon: String
    let action: String
    var text: String?
    /// False when another button is the main one.
    var isMain = true
    let perform: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Icon(icon, size: 64).foregroundStyle(Theme.muted)
            if let text { Text(text).foregroundStyle(Theme.muted) }
            Button(action: perform) {
                Text(action)
                    .fontWeight(.medium)
                    .foregroundStyle(isMain ? Theme.onAccent : Theme.ink)
                    .padding(.horizontal, 24)
                    .frame(minHeight: 48)
                    .background(isMain ? Theme.accent : .clear, in: .capsule)
                    .overlay { if !isMain { Capsule().stroke(Theme.lineStrong) } }
            }
            .buttonStyle(.plain)
        }
    }
}
