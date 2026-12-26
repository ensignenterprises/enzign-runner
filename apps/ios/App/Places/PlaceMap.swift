import RunnerCore
import SwiftUI

/// The small map of a route or hill. It can't be moved, so the page scrolls.
struct PlaceMap: View {
    /// Nil until it is made.
    let drawing: PlaceDrawing?
    @Binding var hidesEnds: Bool

    var body: some View {
        ZStack {
            if let drawing, !drawing.lines.isEmpty {
                canvas(drawing)
            } else {
                // Even an empty map would show where the hidden route is.
                Theme.surface
            }
        }
        .overlay(alignment: .bottomTrailing) {
            MapToggle(icon: hidesEnds ? "eye-off" : "eye", label: "Hide start and finish", isOn: hidesEnds) {
                hidesEnds.toggle()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
    }

    private func canvas(_ drawing: PlaceDrawing) -> some View {
        MapCanvas(
            lines: drawing.lines, markers: drawing.start.map { [MapCanvas.Marker("start", at: $0, .ring)] } ?? [],
            focus: drawing.part.flatMap { $0 }, isInteractive: false,
            // The status bar, and the button at the bottom.
            insets: EdgeInsets(top: 60, leading: 12, bottom: 64, trailing: 12)
        )
        // Another way starts with a new map. Staying framed on the whole route
        // would give the hidden ends away.
        .id(drawing.key)
        .accessibilityHidden(true)
    }
}

/// What the small map shows: the way of the best attempt.
struct PlaceDrawing: Sendable {
    /// What it was made for.
    struct Key: Hashable, Sendable {
        let attempt: Attempt
        let isHill: Bool
        let hidesEnds: Bool
    }

    let key: Key
    /// The route or the hill. Empty when there is nothing to show.
    let part: [[RouteTrack.Place]]
    let lines: [MapCanvas.Line]
    /// Nil when starts are hidden.
    let start: RouteTrack.Place?

    /// Off the main thread, because the route is read from a file.
    nonisolated static func make(_ key: Key, from history: HistoryModel) async -> PlaceDrawing {
        let track = await history.track(of: key.attempt, hidingEnds: key.hidesEnds)
        let whole = (track?.lines ?? []).map { RouteTrack.simplified($0) }
        let part = !key.isHill ? whole
            : (track?.part(from: key.attempt.start, to: key.attempt.end) ?? []).map { RouteTrack.simplified($0) }
        guard !part.isEmpty else { return PlaceDrawing(key: key, part: [], lines: [], start: nil) }
        var lines = [MapCanvas.Line(parts: whole, color: Theme.paper, width: 8)]
        // The run that a hill is a part of.
        if key.isHill { lines.append(MapCanvas.Line(parts: whole, color: Theme.lineStrong, width: 3)) }
        lines.append(MapCanvas.Line(parts: part, color: Theme.ink))
        return PlaceDrawing(key: key, part: part, lines: lines, start: key.hidesEnds ? nil : part[0].first)
    }
}
