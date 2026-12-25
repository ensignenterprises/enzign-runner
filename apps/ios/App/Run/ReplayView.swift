import RunnerCore
import SwiftUI

/// Plays the run back on the map. The time in the run is the only thing that
/// moves; everything on screen follows from it.
struct ReplayView: View {
    let map: RouteMap
    let replay: RunReplay
    let strip: ElevationStrip?
    let format: RunFormat

    /// Seconds into the run.
    @State private var time = 0.0
    @State private var speed = 1.0
    @State private var isPlaying = false
    @State private var isScrubbing = false
    @State private var camera: ChaseCamera
    @State private var follows = true
    /// The person moved the map, so it stays where they left it.
    @State private var wasMoved = false
    @State private var isTilted = true
    @State private var isSatellite = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.dynamicTypeSize) private var textSize

    init(map: RouteMap, replay: RunReplay, strip: ElevationStrip?, format: RunFormat) {
        self.map = map
        self.replay = replay
        self.strip = strip
        self.format = format
        _camera = State(initialValue: ChaseCamera(replay))
    }

    var body: some View {
        let moment = replay.moment(at: time)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                canvas(moment).ignoresSafeArea(edges: .top)
                mapButtons
            }
            panel(moment)
        }
        .background(Theme.paper)
        .background { ticker }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { isPlaying = false }
        }
    }

    // MARK: Map

    private func canvas(_ moment: RunReplay.Moment) -> some View {
        MapCanvas(
            lines: map.lines(upTo: moment.distance), markers: map.markers(runner: moment.place), camera: view,
            isSatellite: isSatellite, isInteractive: !reducesMotion,
            // The status bar and the buttons below it.
            insets: EdgeInsets(top: 110, leading: 12, bottom: 8, trailing: 12),
            onMove: {
                follows = false
                wasMoved = true
            }
        )
    }

    private var view: MapCanvas.Camera {
        if reducesMotion { return .fit }
        guard follows else { return wasMoved ? .free : .fit }
        return .at(
            latitude: camera.latitude, longitude: camera.longitude, meters: camera.meters,
            heading: camera.heading, pitch: isTilted ? 60 : 0
        )
    }

    private var mapButtons: some View {
        HStack(spacing: 8) {
            MapToggle(icon: "x", label: "Close") { dismiss() }
            Spacer(minLength: 0)
            // With Reduce Motion the whole route stays in view.
            if !reducesMotion {
                if follows { MapToggle(icon: "box", label: "3D", isOn: isTilted) { isTilted.toggle() } }
                MapToggle(icon: "locate", label: "Follow", isOn: follows) { toggleFollowing() }
            }
            MapToggle(icon: "layers", label: "Satellite", isOn: isSatellite) { isSatellite.toggle() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    // MARK: Panel

    private func panel(_ moment: RunReplay.Moment) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            BigDistance(meters: moment.distance, format: format)
            figures(moment)
            Scrubber(
                strip: strip, share: moment.time / replay.duration, spoken: moment.spoken(format),
                isScrubbing: $isScrubbing
            ) { jump(to: $0 * replay.duration) }
            ZStack {
                Button { togglePlaying() } label: { GoldCircle(icon: isPlaying ? "pause" : "play", size: 60) }
                    .buttonStyle(.plain)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityLabel(isPlaying ? "Pause" : "Play")
                HStack {
                    speedButton
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func figures(_ moment: RunReplay.Moment) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Figure(icon: "clock", label: "Time", value: format.duration(moment.time))
                .frame(maxWidth: .infinity, alignment: .leading)
            Figure(icon: "gauge", label: "Pace", value: format.pace(moment.reading.speed) ?? "–")
                .frame(maxWidth: .infinity, alignment: .leading)
            if map.shadings.contains(where: { $0.metric == .heartRate }) {
                Figure(
                    icon: "heart-pulse", label: "Heart rate",
                    value: moment.reading.heartRate.map(format.heartRate) ?? "–"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
    }

    private var speedButton: some View {
        Button { speed = speed == 4 ? 1 : speed * 2 } label: {
            Text("\(Int(speed))×")
                .monospacedDigit()
                .foregroundStyle(Theme.ink)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Speed")
        .accessibilityValue("\(Int(speed)) times")
    }

    // MARK: Playing

    /// Ticks once per frame, and not at all while nothing plays.
    private var ticker: some View {
        TimelineView(.animation(paused: !isPlaying || isScrubbing)) { context in
            Color.clear.onChange(of: context.date) { last, now in advance(now.timeIntervalSince(last)) }
        }
    }

    private func advance(_ seconds: Double) {
        guard isPlaying, !isScrubbing else { return }
        // The first tick after a pause covers the whole pause.
        let seconds = min(max(seconds, 0), 0.1)
        time = replay.time(after: seconds, from: time, speed: speed)
        if follows { camera.follow(replay.moment(at: time), seconds: seconds) }
        if time >= replay.duration { isPlaying = false }
    }

    private func jump(to newTime: Double) {
        time = newTime
        camera.jump(to: replay.moment(at: newTime))
    }

    private func togglePlaying() {
        if !isPlaying, time >= replay.duration { jump(to: 0) }
        isPlaying.toggle()
    }

    private func toggleFollowing() {
        follows.toggle()
        wasMoved = false
        if follows { camera.jump(to: replay.moment(at: time)) }
    }
}
