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
                        MapToggle(icon: "locate", label: "Follow") { isFollowing = true }.padding(20)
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
                    MapToggle(icon: "lock-open", label: "Lock touch") { isLocked = true }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: isPaused)
    }

    @ViewBuilder private var map: some View {
        if let saved = model.choice.map {
            TrailMap(
                saved: saved, fix: model.fix, walked: model.recorder?.trail ?? [], isFollowing: isFollowing,
                insets: EdgeInsets(top: 60, leading: 12, bottom: 24, trailing: 12), onMove: { isFollowing = false }
            )
            .id(saved.folder)
            .ignoresSafeArea(edges: .top)
            .accessibilityHidden(true)
            .overlay(alignment: .bottomLeading) { MapCredit().padding(8) }
        } else {
            appleMap
        }
    }

    /// The trail to follow, when its map isn't on the phone.
    private var guideLines: [MapCanvas.Line] {
        model.choice.trail.map { [MapCanvas.Line(parts: [$0.places], color: Theme.lineStrong, width: 4)] } ?? []
    }

    private var appleMap: some View {
        MapCanvas(
            lines: guideLines + (model.recorder?.trail ?? []).filter { $0.count > 1 }.map {
                MapCanvas.Line(places: $0, color: Theme.route, width: 6)
            },
            markers: model.fix.map { [$0.marker] } ?? [],
            camera: (isFollowing ? model.fix?.camera(meters: 900) : nil) ?? .free,
            onMove: { isFollowing = false }
        )
        .ignoresSafeArea(edges: .top)
        .accessibilityHidden(true)
        .overlay(alignment: .bottomTrailing) { if model.choice.trail != nil { MapCredit().padding(8) } }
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
                if let watch = model.latestWatch {
                    let fresh = Date.now.timeIntervalSince(watch.pulseDate ?? .distantPast) < 30
                    Figure(icon: "heart-pulse", label: "Heart rate", value: fresh ? watch.bpm.map(format.heartRate) ?? "–" : "–")
                    Figure(icon: "flame", label: "Active calories", value: watch.calories.map(format.energy) ?? "–")
                }
                if let climb = model.recorder?.climb {
                    Figure(icon: "trending-up", label: "Climbed", value: format.height(climb))
                }
                Figure(
                    icon: "repeat", label: "Average pace",
                    value: (time > 0 ? format.pace(distance / time) : nil) ?? "–"
                )
            }
            .font(.title3)
            if let problem = model.problem { ProblemView(problem: problem) }
        }
        .monospacedDigit()
    }

    private var controls: some View {
        HStack(spacing: 32) {
            if isPaused {
                DiscardButton { model.discard() }
                Button { model.resume() } label: { MainCircle(icon: "play", size: 72) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Resume")
                HoldButton(icon: "flag", label: "Finish") { model.finish() }
            } else {
                Button { model.pause() } label: { MainCircle(icon: "pause", size: 72) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pause")
            }
        }
        .padding(.bottom, 12)
    }
}
