import RunnerCore
import SwiftUI

extension Trail.Level {
    /// The shapes of trail signs, so nothing depends on color alone.
    var icon: String {
        switch self {
        case .easy: "circle-filled"
        case .moderate: "square-filled"
        case .hard: "diamond-filled"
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

extension TrailsModel.Reach {
    var icon: String {
        switch self {
        case .phone: "smartphone"
        case .sent: "send"
        case .everyone: "globe"
        }
    }

    var name: String {
        switch self {
        case .phone: "Only on this phone"
        case .sent: "Sent"
        case .everyone: "For everyone"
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

/// One trail in a list. It never loads one of Apple's maps.
struct TrailRow: View {
    let found: TrailList.Found
    let saved: SavedTrail?
    let isFavorite: Bool
    /// Nil for a trail from a list.
    var reach: TrailsModel.Reach?
    let format: RunFormat

    var body: some View {
        let trail = found.trail
        HStack(spacing: 12) {
            TrailPicture(trail: trail, saved: saved, shape: .square)
                .frame(width: 60, height: 60)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(trail.name).font(Theme.serif(.title3)).lineLimit(2).multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let away = found.away { Text(format.total(away)).fixedSize() }
                }
                HStack(spacing: 8) {
                    // Together they are too wide for the largest text.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { figures(trail) }
                        VStack(alignment: .leading, spacing: 2) { figures(trail) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let reach { Icon(reach.icon, size: 16) }
                    if isFavorite { Icon("heart-filled", size: 16) }
                    if saved != nil { Icon("download", size: 16) }
                }
                .foregroundStyle(Theme.muted)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(trail.name)
        .accessibilityValue(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("trail")
    }

    @ViewBuilder private func figures(_ trail: Trail) -> some View {
        HStack(spacing: 8) {
            if let level = trail.level { Icon(level.icon, size: 16).foregroundStyle(Theme.level(level)) }
            Figure(icon: trail.isLoop ? "refresh-cw" : "route", label: "Length", value: format.trailDistance(trail.distance)).fixedSize()
        }
        if let climb = trail.climb {
            Figure(icon: "mountain", label: "Climb", value: format.trailClimb(climb)).fixedSize()
        }
    }

    private var spoken: String {
        let trail = found.trail
        return [
            trail.area, trail.level?.name, format.spokenTrail(trail), found.away.map { "\(format.total($0)) away" },
            reach?.name, isFavorite ? "favorite" : nil, saved != nil ? "downloaded" : nil,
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
                    .fill(Theme.climb.opacity(0.22))
                    line.stroke(Theme.climb, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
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

/// Gets the map around a trail. It fills up on the way, and tapping it then
/// stops. Once the map is there, tapping it asks to remove it.
struct DownloadRow: View {
    let trail: Trail
    /// Nil when nothing is on its way.
    let share: Double?
    let saved: SavedTrail?
    let format: RunFormat
    let start: () -> Void
    let stop: () -> Void
    let remove: () -> Void
    /// What it takes up, or before the download about what it will.
    @State private var bytes: Int?

    var body: some View {
        Button(action: share != nil ? stop : saved != nil ? remove : start) {
            HStack(spacing: 12) {
                Icon(share != nil ? "x" : saved != nil ? "check" : "download")
                Text(share != nil ? "Downloading" : saved != nil ? "Offline map" : "Download map")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(size).monospacedDigit().foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background {
                GeometryReader { area in Theme.line.frame(width: area.size.width * min(max(share ?? 0, 0), 1)) }
            }
            .background(saved == nil ? Theme.surface : .clear)
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(saved == nil ? Theme.lineStrong : Theme.line) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.ink)
        .task(id: saved?.folder) { bytes = await Self.bytes(of: trail, saved) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(share != nil ? "Stop download" : saved != nil ? "Offline map" : "Download map")
        .accessibilityValue(share.map { "\(Int($0 * 100))%" } ?? size)
        .accessibilityHint(share == nil && saved != nil ? "Removes it" : "")
        .accessibilityAddTraits(.isButton)
    }

    private var size: String { bytes.map(saved == nil ? format.expectedSize : format.size) ?? "" }

    /// Off the main thread, because a long trail goes over many tiles.
    private nonisolated static func bytes(of trail: Trail, _ saved: SavedTrail?) async -> Int {
        saved?.bytes ?? TrailPacker.expectedBytes(for: trail)
    }
}

/// A square button that fills up while something downloads. Tapping it then stops.
struct DownloadButton: View {
    /// Nil when nothing is on its way.
    let share: Double?
    let label: String
    let start: () -> Void
    let stop: () -> Void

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
            MapToggle(icon: "download", label: label, action: start)
        }
    }
}
