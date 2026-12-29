import RunnerCore
import SwiftUI

/// Everything about hiking: a search, past hikes, favorites and what is nearby.
struct HikingView: View {
    private enum Shelf { case recent, favorites }

    @Bindable var trails: TrailsModel
    let hikes: HikesModel
    let history: HistoryModel
    let activity: ActivityModel
    let friends: FriendsModel
    @State private var shelf = Shelf.recent
    @State private var showsFilter = false
    @State private var showsRegions = false
    @FocusState private var isTyping: Bool
    private let format = RunFormat.current

    private var isSearching: Bool { !trails.filter.text.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                searchField
                SettingsButton()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if showsFilter {
                        TrailFilterRows(filter: $trails.filter, showsSaved: $trails.showsSaved, format: format).padding(.vertical, 8)
                    } else if isSearching {
                        TrailLevelRow(filter: $trails.filter).padding(.vertical, 8)
                    }
                    if isSearching {
                        Figure(icon: "hash", label: "Trails", value: count).frame(minHeight: 44)
                    } else {
                        shelves
                        if !friends.book.outings.isEmpty { FriendsRow(people: friends.book.people).padding(.top, 16) }
                        nearbyHeader
                    }
                    rows
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
            // A search starts at its top, and leaves the page where it was.
            .id(isSearching)
            .scrollDismissesKeyboard(.immediately)
        }
        .background(Theme.paper)
        .toolbar(.hidden, for: .navigationBar)
        .task { await trails.load() }
        .task(id: trails.query) { await trails.search(trails.query) }
        .task { await trails.whereabouts.follow() }
        .onAppear {
            guard trails.wantsSearch else { return }
            trails.wantsSearch = false
            Task {
                // The keyboard doesn't open while the map still slides away.
                try? await Task.sleep(for: .milliseconds(500))
                isTyping = true
            }
        }
        .sheet(isPresented: $showsRegions) { RegionSheet(model: trails) }
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: 0) {
            Icon("search").foregroundStyle(Theme.muted).padding(.leading, 14).padding(.trailing, 10)
            TextField("Search", text: $trails.filter.text)
                .focused($isTyping)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .foregroundStyle(Theme.ink)
                .accessibilityLabel("Trail or park")
            if isSearching {
                fieldButton("x", "Clear") { trails.filter.text = "" }
            }
            fieldButton("funnel", "Filter", isOn: showsFilter || trails.filter.isOn || trails.showsSaved) { showsFilter.toggle() }
        }
        .frame(minHeight: 48)
        .background(Theme.surface, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(isTyping ? Theme.muted : Theme.lineStrong) }
    }

    private func fieldButton(_ icon: String, _ label: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(isOn ? Theme.ink : Theme.muted)
                .frame(width: 44, height: 48)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// More than these are not looked for.
    private var count: String { "\(trails.found.count)\(trails.found.count == 200 ? "+" : "")" }

    // MARK: Past hikes and favorites

    private var past: [HealthRun] { history.history.runs.filter { $0.activity == .hike } }

    @ViewBuilder private var shelves: some View {
        let past = past
        HStack(spacing: 0) {
            // Side by side they are too wide for the largest text.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { shelfButtons }
                VStack(alignment: .leading, spacing: 0) { shelfButtons }
            }
            Spacer(minLength: 0)
            if shelf == .recent, !past.isEmpty {
                NavigationLink(value: Page.hikes) {
                    Icon("chevron-right")
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .foregroundStyle(Theme.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("All past hikes")
            }
        }
        switch shelf {
        case .recent: if past.isEmpty { noHikes } else { strip { ForEach(past.prefix(12)) { card($0) } } }
        case .favorites:
            let favorites = trails.favoriteTrails
            if favorites.isEmpty {
                NothingHere(icon: "heart", text: "No favorites")
            } else {
                strip { ForEach(favorites) { card($0) } }
            }
        }
    }

    @ViewBuilder private var shelfButtons: some View {
        shelfButton(.recent, icon: "history", word: "Recent")
        shelfButton(.favorites, icon: "heart", word: "Favorites")
    }

    private func shelfButton(_ choice: Shelf, icon: String, word: String) -> some View {
        Button { shelf = choice } label: { SectionWord(icon: icon, word: word, isOn: shelf == choice) }
            .buttonStyle(.plain)
            .accessibilityLabel(word)
            .accessibilityAddTraits(shelf == choice ? .isSelected : [])
    }

    private func strip(@ViewBuilder _ cards: () -> some View) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 10) { cards() }.scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        // The cards go to the edge of the screen while they move.
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .padding(.horizontal, -20)
        // Another row starts at its first card.
        .id(shelf)
    }

    private func card(_ hike: HealthRun) -> some View {
        let trail = hikes.trails[hike.id]
        return NavigationLink(value: Page.run(hike)) {
            HikeCard(
                title: hike.title(trail, format), left: hike.startedAt.label,
                right: trail == nil ? format.duration(hike.time) : hike.distance.map(format.distance) ?? "–"
            ) {
                HikePicture(
                    trail: trail, saved: trail.flatMap { trails.saved($0.id) }, outline: activity.outlines[hike.id], shape: .wide
                )
            }
        }
        .buttonStyle(.plain)
        .task { await activity.appeared(hike) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Hike, \(hike.title(trail, format)), \(hike.startedAt, format: Theme.fullDate)")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("recent hike")
    }

    private func card(_ trail: Trail) -> some View {
        NavigationLink(value: Page.trail(trail.id)) {
            HikeCard(title: trail.name, left: format.trailDistance(trail.distance), right: trail.climb.map(format.trailClimb) ?? "") {
                TrailPicture(trail: trail, saved: trails.saved(trail.id), shape: .wide)
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(trail.name)
        .accessibilityValue(format.spokenTrail(trail))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("favorite")
    }

    @ViewBuilder private var noHikes: some View {
        switch activity.state {
        case .loading: ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        case .needsAccess:
            Button {
                Task {
                    await activity.allowAccess()
                    history.refresh()
                }
            } label: { Chip(icon: "heart-pulse", text: "Connect Health") }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
        case .ready, .failed: NothingHere(icon: Activity.hike.icon, text: "No hikes")
        }
    }

    // MARK: Nearby

    private var nearbyHeader: some View {
        HStack(spacing: 8) {
            // Without a place they are sorted by name.
            if trails.whereabouts.fix == nil {
                SectionWord(icon: "signpost", word: "Trails")
            } else {
                SectionWord(icon: "navigation", word: "Nearby")
            }
            Spacer(minLength: 0)
            if trails.list.count > 0 {
                NavigationLink(value: Page.draw(.here)) { SquareIcon(icon: "map-plus") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a hike")
                NavigationLink(value: Page.trailMap) { SquareIcon(icon: "map") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Trail map")
            }
        }
        .padding(.top, 12)
    }

    @ViewBuilder private var rows: some View {
        if !trails.isLoaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if trails.list.count == 0 {
            RegionRows(model: trails)
        } else if trails.found.isEmpty {
            NothingHere(icon: "signpost", text: "No trails")
            // It can be in a state that isn't on the phone.
            Button { showsRegions = true } label: { Chip(icon: "layers", text: "Regions") }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
        } else {
            ForEach(trails.found) { found in
                NavigationLink(value: Page.trail(found.id)) {
                    TrailRow(
                        found: found, saved: trails.saved(found.id), isFavorite: trails.favorites.contains(found.id),
                        reach: trails.reach(of: found.id), format: format
                    )
                }
                .buttonStyle(.plain)
            }
        }
        // The cards above are from there too.
        if trails.list.count > 0 { MapCredit().frame(maxWidth: .infinity).padding(.top, 12) }
    }
}
