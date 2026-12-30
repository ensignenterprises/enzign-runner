import RunnerCore
import SwiftUI

/// A friend's hike next to others on the same trail, as if they had started
/// together, or a friend's run alone. The time is the only thing that moves.
struct FlyoverView: View {
    let flyover: Flyover
    let format: RunFormat
    private let isHike: Bool
    /// Seconds since everybody's start.
    @State private var time = 0.0
    @State private var isPlaying = false
    @State private var isScrubbing = false
    @State private var camera: FlyoverCamera
    @State private var follows = true
    /// The person moved the map, so it stays where they left it.
    @State private var wasMoved = false
    @State private var isTilted = true
    @AppStorage private var isSatellite: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    init(_ flyover: Flyover, of activity: Activity, format: RunFormat) {
        (self.flyover, self.format, isHike) = (flyover, format, activity == .hike)
        _camera = State(initialValue: FlyoverCamera(flyover))
        _isSatellite = AppStorage(satelliteFor: activity)
    }

    var body: some View {
        let positions = flyover.positions(at: time)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                canvas(positions).ignoresSafeArea(edges: .top)
                ReplayMapButtons(follows: follows, isTilted: $isTilted, isSatellite: $isSatellite) { dismiss() } toggleFollowing: { toggleFollowing() }
            }
            panel(positions)
        }
        .background(Theme.paper)
        .background { ReplayTicker(isRunning: isPlaying && !isScrubbing) { advance($0) } }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { isPlaying = false }
        }
    }

    // MARK: Map

    private func canvas(_ positions: [Flyover.Position]) -> some View {
        MapCanvas(
            lines: [MapCanvas.Line(parts: flyover.way, color: Theme.paper, width: 8), MapCanvas.Line(parts: flyover.way, color: Theme.route)],
            markers: markers(positions), camera: view, isSatellite: isSatellite, isInteractive: !reducesMotion,
            // The status bar and the buttons below it, and the credit.
            insets: EdgeInsets(top: 110, leading: 12, bottom: isHike ? 24 : 8, trailing: 12),
            onMove: {
                follows = false
                wasMoved = true
            }
        )
        .overlay(alignment: .bottomTrailing) { if isHike { MapCredit().padding(8) } }
    }

    /// Names tell them apart, so someone alone has none.
    private func markers(_ positions: [Flyover.Position]) -> [MapCanvas.Marker] {
        positions.map { position in
            let flyer = flyover.flyers.first { $0.id == position.id }, isMe = flyer?.isMe == true
            return MapCanvas.Marker(
                position.id.uuidString, at: position.place, isMe || flyover.flyers.count == 1 ? .dot : .ring,
                label: flyover.flyers.count == 1 ? nil : isMe ? "You" : flyer?.person.name
            )
        }
    }

    private var view: MapCanvas.Camera {
        if reducesMotion { return .fit }
        guard follows else { return wasMoved ? .free : .fit }
        return .at(latitude: camera.latitude, longitude: camera.longitude, meters: camera.meters, heading: camera.heading, pitch: isTilted ? 60 : 0)
    }

    // MARK: Panel

    private func panel(_ positions: [Flyover.Position]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(spacing: 6) {
                ForEach(flyover.flyers) { flyer in row(flyer, positions.first { $0.id == flyer.id }) }
            }
            // More large lines would leave no room for the map.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            Scrubber(strip: flyover.strip, share: time / flyover.duration, spoken: format.spokenDuration(time), isScrubbing: $isScrubbing) {
                jump(to: $0 * flyover.duration)
            }
            HStack(spacing: 12) {
                Text(format.duration(time)).frame(maxWidth: .infinity, alignment: .leading)
                PlayButton(isPlaying: isPlaying) { togglePlaying() }
                Text(format.duration(flyover.duration)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            // The scrubber says both.
            .accessibilityElement(children: .contain)
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func row(_ flyer: Flyover.Flyer, _ position: Flyover.Position?) -> some View {
        let name = flyer.isMe ? "You" : flyer.person.name, behind = (position?.behind ?? 0).rounded()
        return HStack(spacing: 10) {
            Avatar(name, isMe: flyer.isMe, size: 24)
            Text(name).lineLimit(1)
            if behind >= 1 { Text(verbatim: "−" + format.duration(behind)).foregroundStyle(Theme.muted).fixedSize() }
            Spacer(minLength: 8)
            Text(format.duration(flyer.seconds)).fixedSize()
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue((behind >= 1 ? "\(format.spokenDuration(behind)) behind, " : "") + "\(format.spokenDuration(flyer.seconds)) in all")
        .accessibilityIdentifier("flyer")
    }

    // MARK: Playing

    private func advance(_ seconds: Double) {
        guard isPlaying, !isScrubbing else { return }
        time = flyover.time(after: seconds, from: time, speed: 1)
        if follows { camera.follow(time, in: flyover, seconds: seconds) }
        if time >= flyover.duration { isPlaying = false }
    }

    private func jump(to newTime: Double) {
        time = newTime
        camera.jump(to: newTime, in: flyover)
    }

    private func togglePlaying() {
        if !isPlaying, time >= flyover.duration { jump(to: 0) }
        isPlaying.toggle()
    }

    private func toggleFollowing() {
        follows.toggle()
        wasMoved = false
        if follows { camera.jump(to: time, in: flyover) }
    }
}

extension HistoryModel {
    /// What people sent of one trail, the fastest first, and the owner's own hike on
    /// it. The first one leads the camera, and alone that is the friend. Nil
    /// without anybody's flyover.
    func flyover(on trail: Trail, _ outings: [SharedOuting], with mine: OwnTrailTime?, me: SharedOuting.Person) async -> Flyover? {
        let shared = outings.filter(\.hasFlyover)
        guard !shared.isEmpty else { return nil }
        var own: [[(meters: Double, time: Double)]]?
        if let mine { own = await steps(of: mine.hike, along: trail) }
        return await Flyover.make(on: trail, shared, own: own.map { ($0, mine?.seconds ?? 0) }, me: me)
    }
}

/// Away from the screen, because a friend's file can be long.
extension Flyover {
    nonisolated static func make(
        on trail: Trail, _ outings: [SharedOuting], own: (steps: [[(meters: Double, time: Double)]], seconds: Double)?, me: SharedOuting.Person
    ) async -> Flyover? {
        let shared = outings.map { (outing: $0, steps: $0.steps) }.filter { !$0.steps.isEmpty }
        guard !shared.isEmpty else { return nil }
        var hikes = shared.map { (person: $0.outing.by, isMe: false, steps: $0.steps) }
        if let own {
            let slower = shared.count > 1 ? shared.firstIndex { $0.outing.trailTime ?? .infinity > own.seconds } : nil
            hikes.insert((me, true, own.steps), at: slower ?? hikes.count)
        }
        return Flyover(on: trail, hikes)
    }

    nonisolated static func make(_ run: SharedOuting) async -> Flyover? { Flyover(run) }
}
