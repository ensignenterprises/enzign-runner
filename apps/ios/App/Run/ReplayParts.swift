import SwiftUI

/// The buttons on the map of a replay or a flyover.
struct ReplayMapButtons: View {
    let follows: Bool
    @Binding var isTilted: Bool
    @Binding var isSatellite: Bool
    let close: () -> Void
    let toggleFollowing: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    var body: some View {
        HStack(spacing: 8) {
            MapToggle(icon: "x", label: "Close", action: close)
            Spacer(minLength: 0)
            // With Reduce Motion the whole route stays in view.
            if !reducesMotion {
                if follows { MapToggle(icon: "box", label: "3D", isOn: isTilted) { isTilted.toggle() } }
                MapToggle(icon: "locate", label: "Follow", isOn: follows, action: toggleFollowing)
            }
            MapToggle(icon: "layers", label: "Satellite", isOn: isSatellite) { isSatellite.toggle() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

struct PlayButton: View {
    let isPlaying: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) { MainCircle(icon: isPlaying ? "pause" : "play", size: 60) }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
    }
}

/// Ticks once per frame, and not at all while nothing plays.
struct ReplayTicker: View {
    let isRunning: Bool
    /// Gets the seconds since the last frame.
    let advance: (Double) -> Void

    var body: some View {
        TimelineView(.animation(paused: !isRunning)) { context in
            Color.clear.onChange(of: context.date) { last, now in
                // The first tick after a pause covers the whole pause.
                advance(min(max(now.timeIntervalSince(last), 0), 0.1))
            }
        }
    }
}
