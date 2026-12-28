import RunnerCore
import SwiftUI

/// One trail: where it goes, how hard it is, its map for offline, the weather
/// there, and your hikes along it.
struct TrailView: View {
    let id: String
    let model: TrailsModel
    let hikes: HikesModel
    let history: HistoryModel
    let start: (TrailChoice) -> Void
    @State private var isAsking = false
    @State private var isMapOpen = false
    @State private var isSharing = false
    @State private var isPublishing = false
    private let format = RunFormat.current

    var body: some View {
        Group {
            if let trail = model.trail(id) {
                page(trail)
            } else {
                // Such as after its region was removed.
                VStack(spacing: 24) {
                    Icon("signpost", size: 64)
                    Text("Not there anymore")
                }
                .foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.whereabouts.follow() }
    }

    private func page(_ trail: Trail) -> some View {
        let saved = model.saved(trail.id)
        return MapPage(height: 320) {
            TrailPageMap(trail: trail, saved: saved, fix: model.whereabouts.fix) { isMapOpen = true }
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(trail.name).font(Theme.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
                    about(trail).foregroundStyle(Theme.muted).accessibilityElement(children: .combine)
                }
                TrailFigures(trail: trail, format: format).font(.title3)
                DownloadRow(
                    trail: trail, share: model.downloads[trail.id], saved: saved, format: format,
                    start: { model.save(trail) }, stop: { model.cancel(trail.id) }, remove: { isAsking = true }
                )
                .confirmationDialog("Remove the offline map?", isPresented: $isAsking, titleVisibility: .visible) {
                    Button("Remove map", role: .destructive) { if let saved { model.remove(saved) } }
                }
                if let problem = model.problem {
                    Figure(icon: "triangle-alert", label: "Problem", value: problem.text)
                }
                TrailProfile(heights: trail.heights, format: format)
                TrailWeather(trail: trail, format: format)
                if let notes = trail.notes { Text(notes) }
                yourHikes(trail)
            }
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            Button { start(TrailChoice(trail, saved: saved)) } label: { GoldCircle(icon: "navigation", size: 60) }
                .buttonStyle(.plain)
                .accessibilityLabel("Start")
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Theme.paper)
        }
        .toolbar {
            if model.own.hike(trail.id) != nil {
                RoundBarItem {
                    NavigationLink(value: Page.draw(.edit(trail.id))) { SquareIcon(icon: "pencil", isOn: true) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit")
                }
                // A file can be someone's recording, so it isn't passed on.
                if model.own.hike(trail.id)?.isMine == true {
                    RoundBarItem { MapToggle(icon: "share", label: "Share") { isSharing = true } }
                }
            }
            RoundBarItem {
                let isFavorite = model.favorites.contains(trail.id)
                MapToggle(icon: isFavorite ? "heart-filled" : "heart", label: "Favorite", isOn: isFavorite) {
                    model.toggleFavorite(trail)
                }
            }
        }
        .sheet(isPresented: $isSharing) { ShareHikeSheet(trail: trail) { isPublishing = true } }
        .navigationDestination(isPresented: $isPublishing) {
            PublishView(id: trail.id, trails: model) { isPublishing = false }
        }
        .fullScreenCover(isPresented: $isMapOpen) {
            if let saved { OfflineMapView(saved: saved, whereabouts: model.whereabouts) }
        }
    }

    /// On one line, or with a long name of a park below the rest.
    private func about(_ trail: Trail) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                level(trail)
                reach(trail)
                if let area = trail.area { Text(area).lineLimit(1) }
                Spacer(minLength: 0)
                away(trail)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 16) {
                    level(trail)
                    reach(trail)
                    Spacer(minLength: 0)
                    away(trail)
                }
                if let area = trail.area { Text(area) }
            }
        }
    }

    @ViewBuilder private func level(_ trail: Trail) -> some View {
        if let level = trail.level {
            HStack(spacing: 6) {
                Icon(level.icon, size: 16)
                Text(level.name)
            }
            .fixedSize()
        }
    }

    /// Who has it, for a hike that someone added.
    @ViewBuilder private func reach(_ trail: Trail) -> some View {
        if let reach = model.reach(of: trail.id) {
            Icon(reach.icon, size: 16).accessibilityElement(children: .ignore).accessibilityLabel(reach.name)
        }
    }

    @ViewBuilder private func away(_ trail: Trail) -> some View {
        if let fix = model.whereabouts.fix {
            let meters = trail.away(fromLatitude: fix.latitude, longitude: fix.longitude)
            Figure(icon: "navigation", label: "Away", value: format.total(meters)).fixedSize()
        }
    }

    @ViewBuilder private func yourHikes(_ trail: Trail) -> some View {
        let own = hikes.hikes(along: trail, in: history.history)
        if !own.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionWord(icon: "history", word: "Your hikes")
                ForEach(own) { hike in
                    NavigationLink(value: Page.run(hike)) {
                        HStack(spacing: 16) {
                            Text(hike.startedAt.label).frame(maxWidth: .infinity, alignment: .leading)
                            Text(hike.distance.map(format.distance) ?? "–").foregroundStyle(Theme.muted)
                            Text(format.duration(hike.time))
                        }
                        .monospacedDigit()
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("own hike")
                }
            }
        }
    }
}

/// Where a trail goes: on its offline map, or else on Apple's.
struct TrailPageMap: View {
    let trail: Trail
    let saved: SavedTrail?
    var fix: Fix?
    /// Nil when the map doesn't open.
    var onOpen: (() -> Void)?

    // The status bar, and the credit at the bottom.
    private let insets = EdgeInsets(top: 60, leading: 12, bottom: 24, trailing: 12)

    var body: some View {
        Group {
            if let saved { offline(saved) } else { online }
        }
        .overlay(alignment: .bottomTrailing) { MapCredit().padding(8) }
    }

    private func offline(_ saved: SavedTrail) -> some View {
        TrailMap(saved: saved, fix: fix, isInteractive: false, insets: insets)
            // Another download is another map.
            .id(saved.folder)
            .accessibilityHidden(true)
            .overlay {
                if let onOpen {
                    // The map itself takes no touches, so the page scrolls.
                    Color.clear.contentShape(.rect).onTapGesture(perform: onOpen)
                        .accessibilityElement()
                        .accessibilityLabel("Open map")
                        .accessibilityAddTraits(.isButton)
                }
            }
    }

    private var online: some View {
        let lines = [trail.places] + trail.sidePlaces
        return MapCanvas(
            lines: [MapCanvas.Line(parts: lines, color: Theme.paper, width: 8), MapCanvas.Line(parts: lines, color: Theme.ink)],
            markers: trail.places.first.map { [MapCanvas.Marker("start", at: $0, .ring)] } ?? [],
            isInteractive: false, insets: insets
        )
        .accessibilityHidden(true)
    }
}

/// The whole screen as a map, for finding the way without a signal.
struct OfflineMapView: View {
    let saved: SavedTrail
    let whereabouts: Whereabouts
    @State private var isFollowing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        TrailMap(
            saved: saved, fix: whereabouts.fix, isFollowing: isFollowing,
            insets: EdgeInsets(top: 60, leading: 12, bottom: 40, trailing: 12), onMove: { isFollowing = false }
        )
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .overlay(alignment: .top) {
            HStack {
                MapToggle(icon: "x", label: "Close") { dismiss() }
                Spacer()
                if whereabouts.fix != nil {
                    MapToggle(icon: "locate", label: "Follow", isOn: isFollowing) { isFollowing.toggle() }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
        .overlay(alignment: .bottomTrailing) { MapCredit().padding(8) }
        .background(Theme.paper)
        .task { await whereabouts.follow() }
    }
}
