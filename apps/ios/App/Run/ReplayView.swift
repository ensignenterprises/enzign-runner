import RunnerCore
import SwiftUI

/// Plays the run back on the map, alone or next to earlier ones. The time in
/// the run is the only thing that moves; everything on screen follows from it.
struct ReplayView: View {
    let map: RouteMap
    let replay: RunReplay
    let strip: ElevationStrip?
    let format: RunFormat
    let race: Race?
    /// The part of the route to light, such as one hill. Nil for all of it.
    let part: [[RouteTrack.Place]]?
    /// Seconds and meters into the run where the replay begins, and the seconds
    /// where it is over.
    private let start: Double
    private let startMeters: Double
    private let end: Double
    /// What the labels on the map say, by run.
    private let dates: [UUID: String]
    private let ownDate: String

    /// Seconds into the run.
    @State private var time: Double
    @State private var speed = 1.0
    @State private var isPlaying = false
    @State private var isScrubbing = false
    @State private var camera: ChaseCamera
    @State private var follows = true
    /// The person moved the map, so it stays where they left it.
    @State private var wasMoved = false
    @State private var isTilted = true
    @AppStorage private var isSatellite: Bool
    @State private var showsRivals = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.dynamicTypeSize) private var textSize

    /// A race on one hill plays only the hill.
    init(
        map: RouteMap, replay: RunReplay, strip: ElevationStrip?, startedAt: Date, race: Race?,
        part: [[RouteTrack.Place]]? = nil, format: RunFormat
    ) {
        self.map = map
        self.replay = replay
        self.strip = strip
        self.format = format
        self.race = race
        self.part = part
        _isSatellite = AppStorage(satelliteFor: map.activity)
        start = race?.start ?? 0
        end = race?.end ?? replay.duration
        let first = replay.moment(at: start)
        startMeters = first.distance
        let rivals = (race?.rivals ?? []).map(\.attempt), days = ([startedAt] + rivals.map(\.startedAt)).map(\.label)
        /// With the time of day when two of them are from one day.
        func label(_ date: Date, _ day: String) -> String {
            guard days.count(where: { $0 == date.label }) > 1 else { return day }
            return "\(day) \(date.formatted(date: .omitted, time: .shortened))"
        }
        dates = Dictionary(rivals.map { ($0.id, label($0.startedAt, $0.startedAt.label)) }) { first, _ in first }
        ownDate = label(startedAt, Calendar.current.isDateInToday(startedAt) ? "Today" : startedAt.label)
        var camera = ChaseCamera(replay, over: replay.moment(at: end).distance - startMeters)
        if start > 0 { camera.jump(to: first) }
        _camera = State(initialValue: camera)
        _time = State(initialValue: start)
    }

    var body: some View {
        let moment = replay.moment(at: time), rivals = race?.positions(at: moment, on: map.track) ?? []
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                canvas(moment, rivals).ignoresSafeArea(edges: .top)
                mapButtons
            }
            panel(moment, rivals)
        }
        .background(Theme.paper)
        .background { ticker }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { isPlaying = false }
        }
    }

    // MARK: Map

    private func canvas(_ moment: RunReplay.Moment, _ rivals: [Race.Position]) -> some View {
        MapCanvas(
            lines: map.lines(upTo: moment.distance, along: part), markers: markers(moment, rivals), camera: view,
            focus: (part ?? []).flatMap { $0 }, isSatellite: isSatellite, isInteractive: !reducesMotion,
            // The status bar and the buttons below it.
            insets: EdgeInsets(top: 110, leading: 12, bottom: 8, trailing: 12),
            onMove: {
                follows = false
                wasMoved = true
            }
        )
    }

    /// Labels tell the runs apart, so a run alone has none.
    private func markers(_ moment: RunReplay.Moment, _ rivals: [Race.Position]) -> [MapCanvas.Marker] {
        guard showsRivals, race != nil else { return map.markers(runner: moment.place) }
        return map.markers(runner: moment.place, label: ownDate) + rivals.compactMap { rival in
            rival.place.map { MapCanvas.Marker(rival.id.uuidString, at: $0, .ring, label: dates[rival.id]) }
        }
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

    private func panel(_ moment: RunReplay.Moment, _ rivals: [Race.Position]) -> some View {
        // Counts from the foot of the hill in a race on one.
        var shown = moment
        shown.time -= start
        shown.distance -= startMeters
        return VStack(alignment: .leading, spacing: 12) {
            header(shown, rivals)
            figures(shown)
            Scrubber(
                strip: strip, share: shown.time / (end - start), spoken: shown.spoken(format), isScrubbing: $isScrubbing
            ) { jump(to: start + $0 * (end - start)) }
            ZStack {
                Button { togglePlaying() } label: { MainCircle(icon: isPlaying ? "pause" : "play", size: 60) }
                    .buttonStyle(.plain)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityLabel(isPlaying ? "Pause" : "Play")
                HStack {
                    speedButton
                    Spacer()
                    if race != nil {
                        IconToggle(icon: "users", label: "Past runs", isOn: showsRivals) { showsRivals.toggle() }
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func header(_ moment: RunReplay.Moment, _ rivals: [Race.Position]) -> some View {
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return layout {
            BigDistance(meters: moment.distance, format: format)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !rivals.isEmpty {
                VStack(alignment: .trailing, spacing: 2) {
                    ForEach(rivals) { rival in
                        if showsRivals {
                            RivalGap(date: dates[rival.id] ?? "", gap: rival.gap, format: format)
                        } else {
                            // Keeps its place, so the map doesn't jump.
                            Text(verbatim: " ").font(.subheadline).accessibilityHidden(true)
                        }
                    }
                }
                // Four larger lines would leave no room for the map.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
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
        // One hill takes as long to play as a whole run.
        time = min(end, replay.time(after: seconds, from: time, speed: speed * (end - start) / replay.duration))
        if follows { camera.follow(replay.moment(at: time), seconds: seconds) }
        if time >= end { isPlaying = false }
    }

    private func jump(to newTime: Double) {
        time = newTime
        camera.jump(to: replay.moment(at: newTime))
    }

    private func togglePlaying() {
        if !isPlaying, time >= end { jump(to: start) }
        isPlaying.toggle()
    }

    private func toggleFollowing() {
        follows.toggle()
        wasMoved = false
        if follows { camera.jump(to: replay.moment(at: time)) }
    }
}

/// How far ahead of or behind an earlier run the runner is.
private struct RivalGap: View {
    let date: String
    /// Seconds ahead, or behind when it is less than zero. Nil where one of the
    /// two went another way, or had no GPS.
    let gap: Double?
    let format: RunFormat

    var body: some View {
        let seconds = (gap ?? 0).rounded()
        HStack(spacing: 6) {
            Text(date).foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                Icon(seconds == 0 ? "move-right" : seconds > 0 ? "chevrons-up" : "chevrons-down", size: 16)
                Text(format.duration(abs(seconds)))
            }
            // Keeps its place, so the dates don't jump.
            .opacity(gap == nil ? 0 : 1)
        }
        .font(.subheadline)
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(Theme.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Against \(date)")
        .accessibilityValue(spoken(seconds))
    }

    private func spoken(_ seconds: Double) -> String {
        guard gap != nil else { return "Not known here" }
        return seconds == 0 ? "Even" : "\(format.spokenDuration(abs(seconds))) \(seconds > 0 ? "ahead" : "behind")"
    }
}
