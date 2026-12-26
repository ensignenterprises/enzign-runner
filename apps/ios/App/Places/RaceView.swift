import RunnerCore
import SwiftUI

/// The best attempt on a route or hill, played back next to the best others.
struct RaceView: View {
    private struct Loaded {
        let map: RouteMap
        let replay: RunReplay
        let strip: ElevationStrip?
        let race: Race?
        /// Only the hill, in a race on one.
        let part: [[RouteTrack.Place]]?
    }

    private enum Phase {
        case loading, failed
        case ready(Loaded)
    }

    let place: MyPlace
    let hidesEnds: Bool
    let history: HistoryModel
    let source: any RunSource
    let format: RunFormat
    @State private var phase = Phase.loading
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch phase {
        case .loading:
            waiting { ProgressView() }
        case .failed:
            waiting { EmptyStateView(icon: "rotate-cw", action: "Try again") { phase = .loading } }
        case .ready(let loaded):
            ReplayView(
                map: loaded.map, replay: loaded.replay, strip: loaded.strip, startedAt: place.attempts.best.startedAt,
                race: loaded.race, part: loaded.part, format: format
            )
        }
    }

    private func waiting(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                MapToggle(icon: "x", label: "Close") { dismiss() }.padding(.horizontal, 20).padding(.top, 8)
            }
            .background(Theme.paper)
            .task { await load() }
    }

    private func load() async {
        guard case .loading = phase else { return }
        let (best, rivals) = place.attempts.bestRace, hill = place.isHill ? best : nil
        guard let run = try? await RunModel.analyze(best.run, from: source), let whole = run.map,
              let shown = run.shownMap(hidingEnds: hidesEnds), let replay = shown.replay else {
            if !Task.isCancelled { phase = .failed }
            return
        }
        let race = await history.race(run.analysis, on: whole.track, during: hill, against: rivals)
        guard !Task.isCancelled else { return }
        // Without a race the whole run plays, also from a hill.
        guard let race, let hill else {
            phase = .ready(Loaded(map: shown, replay: replay, strip: run.strip, race: race, part: nil))
            return
        }
        phase = .ready(Loaded(
            map: shown, replay: replay, strip: ElevationStrip(run.analysis, from: race.start, to: race.end), race: race,
            part: shown.part(from: hill.start, to: hill.end)
        ))
    }
}
