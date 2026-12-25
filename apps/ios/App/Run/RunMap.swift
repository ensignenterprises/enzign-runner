import RunnerCore
import SwiftUI

/// The route at the top of a run. It can't be moved, so the page scrolls.
struct RunMap: View {
    let map: RouteMap
    /// The same map, or the one without the start and finish. Nil when that
    /// leaves nothing.
    let shown: RouteMap?
    let selected: Stretch?
    let cursor: Double?
    @Binding var metric: Metric
    @Binding var hidesEnds: Bool
    let openReplay: () -> Void
    /// The part of the route for the selected row. Kept, because the cursor
    /// draws the map again many times a second.
    @State private var lit: (parts: [[RouteTrack.Place]], hidesEnds: Bool)?

    var body: some View {
        ZStack {
            if let shown {
                canvas(shown)
            } else {
                // Even an empty map would show where the hidden route is.
                Theme.surface
            }
        }
        .overlay(alignment: .bottom) { buttons }
        .onChange(of: selected) { light() }
        .onChange(of: hidesEnds) { light() }
    }

    private func canvas(_ shown: RouteMap) -> some View {
        MapCanvas(
            // Never the part of the other map, which can reach into the hidden ends.
            lines: shown.lines(by: metric, lighting: lit.flatMap { $0.hidesEnds == hidesEnds ? $0.parts : nil }),
            markers: shown.markers(runner: cursor.flatMap { shown.track.place(at: $0) }),
            // Staying framed on the whole route would give the hidden ends away.
            fitKey: hidesEnds ? 1 : 0,
            isInteractive: false,
            // The status bar, and the buttons at the bottom.
            insets: EdgeInsets(top: 60, leading: 12, bottom: 64, trailing: 12),
            onTap: { _, _ in
                if shown.replay != nil { openReplay() }
            }
        )
        .accessibilityHidden(true)
    }

    private func light() {
        lit = selected.map { (parts: shown?.part(of: $0) ?? [], hidesEnds: hidesEnds) }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            ForEach(map.shadings) { shading in
                MapToggle(icon: shading.metric.icon, label: shading.metric.name, isOn: metric == shading.metric) {
                    metric = shading.metric
                }
            }
            Spacer(minLength: 0)
            MapToggle(icon: hidesEnds ? "eye-off" : "eye", label: "Hide start and finish", isOn: hidesEnds) {
                hidesEnds.toggle()
            }
            if shown?.replay != nil { MapToggle(icon: "rotate-ccw", label: "Replay", action: openReplay) }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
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

/// What the darkest and the brightest part of the route stand for.
struct MapLegend: View {
    let shading: RouteMap.Shading
    let format: RunFormat

    var body: some View {
        let low = shading.metric.shadeText(shading.route.low, format: format)
        let high = shading.metric.shadeText(shading.route.high, format: format)
        HStack(spacing: 6) {
            Text(low)
            HStack(spacing: 3) {
                ForEach(Theme.shades.indices, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2).fill(Theme.shades[index]).frame(width: 14, height: 4)
                }
            }
            Text(high)
        }
        .font(.caption)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .foregroundStyle(Theme.muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(shading.metric.name) on the map: \(low) to \(high)")
    }
}
