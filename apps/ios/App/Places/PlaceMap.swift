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
            lines: drawing.lines, markers: drawing.way.start.map { [MapCanvas.Marker("start", at: $0, .ring)] } ?? [],
            focus: drawing.way.part.flatMap { $0 }, isInteractive: false,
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
    let way: PlaceWay
    let lines: [MapCanvas.Line]

    /// Off the main thread, because the route is read from a file.
    nonisolated static func make(_ key: Key, from history: HistoryModel) async -> PlaceDrawing {
        let way = await history.way(of: key.attempt, isHill: key.isHill, hidingEnds: key.hidesEnds)
        guard !way.part.isEmpty else { return PlaceDrawing(key: key, way: way, lines: []) }
        var lines = [MapCanvas.Line(parts: way.whole, color: Theme.paper, width: 8)]
        // The run that a hill is a part of.
        if key.isHill { lines.append(MapCanvas.Line(parts: way.whole, color: Theme.lineStrong, width: 3)) }
        lines.append(MapCanvas.Line(parts: way.part, color: Theme.route))
        return PlaceDrawing(key: key, way: way, lines: lines)
    }
}
