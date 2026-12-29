import RunnerCore
import SwiftUI

/// One trail: where it goes, how hard it is, its map for offline, the weather
/// there, and your hikes along it.
struct TrailView: View {
    let id: String
    let model: TrailsModel
    let hikes: HikesModel
    let history: HistoryModel
    let friends: FriendsModel
    @Environment(GroupsModel.self) private var groups
    let start: (TrailChoice) -> Void
    /// The owner's own time over the whole trail.
    @State private var best: OwnTrailTime?
    /// Everybody who shared how they went, once it is opened.
    @State private var flyover: Flyover?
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
                bestTimes(trail)
                yourHikes(trail)
            }
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .task(id: hikes.trails.count) { best = await history.bestTime(on: trail, by: hikes) }
        .safeAreaInset(edge: .bottom) {
            Button { start(TrailChoice(trail, saved: saved)) } label: { MainCircle(icon: "navigation", size: 60) }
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
            FullTrailMap(trail: trail, saved: saved, whereabouts: model.whereabouts)
        }
        .fullScreenCover(isPresented: Binding { flyover != nil } set: { if !$0 { flyover = nil } }) { [flyover] in
            if let flyover { FlyoverView(flyover, of: .hike, format: format) }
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
                Icon(level.icon, size: 16).foregroundStyle(Theme.level(level))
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

    /// Who was the fastest over the whole trail, once a friend is in it.
    @ViewBuilder private func bestTimes(_ trail: Trail) -> some View {
        let theirs = friends.book.times(on: trail.id, and: groups.outings)
        if !theirs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    SectionWord(icon: "trophy", word: "Best times")
                    Spacer(minLength: 8)
                    let shared = withFlyover(theirs)
                    if !shared.isEmpty, shared.count > 1 || best != nil {
                        MapToggle(icon: "play", label: "Fly together") {
                            Task { flyover = await history.flyover(on: trail, shared, with: best, me: friends.book.me) }
                        }
                    }
                }
                let ahead = theirs.filter { $0.seconds < best?.seconds ?? .infinity }
                ForEach(Array(ahead.enumerated()), id: \.element.id) { index, time in friend(time, rank: index + 1) }
                if let best {
                    NavigationLink(value: Page.run(best.hike)) {
                        RankRow(
                            rank: ahead.count + 1, name: "You", isMe: true, value: "~" + format.duration(best.seconds),
                            spoken: "about " + format.spokenDuration(best.seconds), detail: best.hike.startedAt.label
                        )
                    }
                    .buttonStyle(.plain)
                }
                ForEach(Array(theirs.dropFirst(ahead.count).enumerated()), id: \.element.id) { index, time in
                    friend(time, rank: ahead.count + index + (best == nil ? 1 : 2))
                }
            }
        }
    }

    /// The fastest ones who shared their flyover. More would only hide each other.
    private func withFlyover(_ times: [FriendBook.Time]) -> [SharedOuting] {
        Array(times.compactMap { friends.book.outing($0.outing) ?? groups.outing($0.outing) }.filter(\.hasFlyover).prefix(4))
    }

    private func friend(_ time: FriendBook.Time, rank: Int) -> some View {
        NavigationLink(value: Page.friend(time.outing)) {
            RankRow(
                rank: rank, name: time.person.name, isMe: false, value: "~" + format.duration(time.seconds),
                spoken: "about " + format.spokenDuration(time.seconds), detail: (friends.book.outing(time.outing) ?? groups.outing(time.outing))?.date?.label
            )
        }
        .buttonStyle(.plain)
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
                            Icon("chevron-right", size: 16).foregroundStyle(Theme.muted)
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

/// Where a trail goes: on its offline map, or else on Apple's, which can also
/// show the ground from above.
struct TrailPageMap: View {
    let trail: Trail
    let saved: SavedTrail?
    var fix: Fix?
    /// Nil when the map doesn't open.
    var onOpen: (() -> Void)?
    @AppStorage(FullTrailMap.satelliteKey) private var isSatellite = false

    // The status bar, and the credit at the bottom.
    private let insets = EdgeInsets(top: 60, leading: 12, bottom: 24, trailing: 12)
    /// A page without the button always shows the plain map.
    private var showsSatellite: Bool { isSatellite && onOpen != nil }

    var body: some View {
        Group {
            if let saved, !showsSatellite { offline(saved) } else { online }
        }
        .accessibilityHidden(true)
        .overlay {
            if let onOpen {
                // The offline map takes no touches, so the page scrolls. Apple's
                // gets its own, or nobody could tap its Legal link.
                Color.clear.contentShape(.rect).onTapGesture(perform: onOpen)
                    .allowsHitTesting(saved != nil && !showsSatellite)
                    .accessibilityElement()
                    .accessibilityLabel("Open map")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onOpen() }
            }
        }
        .overlay(alignment: .bottomTrailing) { MapCredit().padding(8) }
        .overlay(alignment: .bottomLeading) {
            if onOpen != nil {
                // Above Apple's logo.
                MapToggle(icon: "layers", label: "Satellite", isOn: isSatellite) { isSatellite.toggle() }
                    .padding(.leading, 20)
                    .padding(.bottom, 44)
            }
        }
    }

    private func offline(_ saved: SavedTrail) -> some View {
        TrailMap(saved: saved, fix: fix, isInteractive: false, insets: insets)
            // Another download is another map.
            .id(saved.folder)
    }

    private var online: some View {
        MapCanvas(
            lines: trail.mapLines, markers: trail.startMarkers, isSatellite: showsSatellite, isInteractive: false, insets: insets,
            onTap: { _, _, _ in onOpen?() }
        )
    }
}

extension Trail {
    fileprivate var mapLines: [MapCanvas.Line] {
        let lines = [places] + sidePlaces
        return [MapCanvas.Line(parts: lines, color: Theme.paper, width: 8), MapCanvas.Line(parts: lines, color: Theme.route)]
    }

    fileprivate var startMarkers: [MapCanvas.Marker] { places.first.map { [MapCanvas.Marker("start", at: $0, .ring)] } ?? [] }
}

/// The whole screen as a map: the offline one, for finding the way without a
/// signal, or Apple's.
struct FullTrailMap: View {
    static let satelliteKey = "satellite-trail"

    let trail: Trail
    let saved: SavedTrail?
    let whereabouts: Whereabouts
    @AppStorage(FullTrailMap.satelliteKey) private var isSatellite = false
    @State private var isFollowing = false
    /// The person moved Apple's map, so it stays where they left it.
    @State private var wasMoved = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let saved, !isSatellite {
                TrailMap(saved: saved, fix: whereabouts.fix, isFollowing: isFollowing, insets: insets, onMove: { isFollowing = false })
            } else {
                MapCanvas(
                    lines: trail.mapLines, markers: trail.startMarkers + (whereabouts.fix.map { [$0.marker] } ?? []), camera: camera,
                    isSatellite: isSatellite, insets: insets,
                    onMove: {
                        isFollowing = false
                        wasMoved = true
                    }
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .overlay(alignment: .top) {
            HStack {
                MapToggle(icon: "x", label: "Close") { dismiss() }
                Spacer()
                if whereabouts.fix != nil {
                    MapToggle(icon: "locate", label: "Follow", isOn: isFollowing) {
                        isFollowing.toggle()
                        wasMoved = false
                    }
                }
                MapToggle(icon: "layers", label: "Satellite", isOn: isSatellite) {
                    isSatellite.toggle()
                    // The other map begins with the whole trail.
                    wasMoved = false
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
        .overlay(alignment: .bottomTrailing) { MapCredit().padding(8) }
        .background(Theme.paper)
        .task { await whereabouts.follow() }
    }

    private let insets = EdgeInsets(top: 60, leading: 12, bottom: 40, trailing: 12)

    private var camera: MapCanvas.Camera {
        if isFollowing, let fix = whereabouts.fix { return fix.camera(meters: 1200) }
        return wasMoved ? .free : .fit
    }
}
