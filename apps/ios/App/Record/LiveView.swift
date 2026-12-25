import RunnerCore
import SwiftUI

/// The run in progress, readable at arm's length.
struct LiveView: View {
    let model: RecordModel
    let format: RunFormat
    @State private var isFollowing = true
    @State private var isLocked = false

    private var isPaused: Bool { model.recorder?.state == .paused }

    var body: some View {
        VStack(spacing: 0) {
            map
                .overlay(alignment: .bottomTrailing) {
                    if !isFollowing {
                        MapButton(icon: "locate", label: "Follow") { isFollowing = true }.padding(20)
                    }
                }
            VStack(alignment: .leading, spacing: 16) {
                // Ticks even when no new position arrives.
                TimelineView(.periodic(from: .now, by: 1)) { _ in numbers }
                controls.frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .allowsHitTesting(!isLocked)
        .overlay(alignment: .topTrailing) {
            Group {
                if isLocked {
                    HoldButton(icon: "lock", label: "Unlock", size: 44) { isLocked = false }
                } else {
                    MapButton(icon: "lock-open", label: "Lock touch") { isLocked = true }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: isPaused)
    }

    private var map: some View {
        MapCanvas(
            lines: (model.recorder?.trail ?? []).filter { $0.count > 1 }.map {
                MapCanvas.Line(places: $0, color: Theme.ink, width: 6)
            },
            markers: model.fix.map { [$0.marker] } ?? [],
            camera: (isFollowing ? model.fix?.camera(meters: 900) : nil) ?? .free,
            onMove: { isFollowing = false }
        )
        .ignoresSafeArea(edges: .top)
        .accessibilityHidden(true)
    }

    private var numbers: some View {
        let distance = model.recorder?.distance ?? 0, time = model.time
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(format.distanceNumber(distance))
                    .font(.system(size: 104, weight: .medium, design: .serif))
                    .foregroundStyle(isPaused ? Theme.muted : Theme.ink)
                Text(format.units.symbol).font(Theme.serif(.title2)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(format.distance(distance))
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 12) {
                Figure(icon: "clock", label: "Time", value: format.duration(time))
                Figure(icon: "gauge", label: "Pace now", value: model.speed.flatMap(format.pace) ?? "–")
                if let climb = model.recorder?.climb {
                    Figure(icon: "trending-up", label: "Climbed", value: format.height(climb))
                }
                Figure(
                    icon: "repeat", label: "Average pace",
                    value: (time > 0 ? format.pace(distance / time) : nil) ?? "–"
                )
            }
            .font(.title3)
            if !model.isSaved { Figure(icon: "triangle-alert", label: "Problem", value: "Storage full") }
        }
        .monospacedDigit()
    }

    private var controls: some View {
        HStack(spacing: 32) {
            if isPaused {
                HoldButton(icon: "trash-2", label: "Discard") { model.discard() }
                Button { model.resume() } label: { GoldCircle(icon: "play", size: 72) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Resume")
                HoldButton(icon: "flag", label: "Finish") { model.finish() }
            } else {
                Button { model.pause() } label: { GoldCircle(icon: "pause", size: 72) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pause")
            }
        }
        .padding(.bottom, 12)
    }
}
