import RunnerCore
import SwiftUI

/// A run or hike that a friend sent.
struct FriendOutingView: View {
    let id: SharedOuting.Key
    /// The group it was opened from. The same one can have come from another with
    /// more or less in it.
    let group: UUID?
    let friends: FriendsModel
    let groups: GroupsModel
    let trails: TrailsModel
    let hikes: HikesModel
    let history: HistoryModel
    @State private var isAsking = false
    /// The owner's own best time on the same trail.
    @State private var mine: OwnTrailTime?
    @State private var flyover: Flyover?
    @State private var isFlying = false
    @Environment(\.dismiss) private var dismiss
    private let format = RunFormat.current

    var body: some View {
        Group {
            if let outing {
                page(outing)
            } else {
                NothingHere(icon: "users", text: "Not there anymore")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// What the flyover and the own time are made of.
    private struct Sources: Equatable {
        let outing: SharedOuting, compared: Int
    }

    private var outing: SharedOuting? {
        if let group { return groups.group(group)?.outings(by: id.person, mine: friends.book.sentOutings).first { $0.key == id } }
        return friends.book.outing(id) ?? groups.outing(id)
    }

    @ViewBuilder private func page(_ outing: SharedOuting) -> some View {
        let route = outing.route.map { $0.map(\.place) }
        Group {
            if let trail = outing.trail {
                MapPage(height: 300) { TrailPageMap(trail: trail, saved: trails.saved(trail.id)) } content: { details(outing) }
            } else if !route.isEmpty {
                MapPage(height: 300) { map(route) } content: { details(outing) }
            } else {
                ScrollView { details(outing) }
            }
        }
        .toolbar {
            // What came from a group goes when its sender takes it back.
            if group == nil, friends.book.outing(id) != nil {
                RoundBarItem { MapToggle(icon: "trash-2", label: "Remove") { isAsking = true } }
            }
        }
        .confirmationDialog("Remove what \(outing.by.name) sent?", isPresented: $isAsking, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                friends.remove(id)
                dismiss()
            }
        }
        .safeAreaInset(edge: .bottom) {
            if flyover != nil {
                Button { isFlying = true } label: { MainCircle(icon: "play", size: 60) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Flyover")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.paper)
            }
        }
        .fullScreenCover(isPresented: $isFlying) { [flyover] in
            if let flyover { FlyoverView(flyover, of: outing.activity, format: format) }
        }
        .task(id: Sources(outing: outing, compared: hikes.trails.count)) {
            // Its sender can take the flyover back at any time.
            if !outing.hasFlyover { (flyover, isFlying) = (nil, false) }
            if let trail = outing.trail {
                mine = await history.bestTime(on: trail, by: hikes)
                let new = await history.flyover(on: trail, [outing], with: mine, me: friends.book.me)
                if !Task.isCancelled { flyover = new }
            } else {
                let new = await Flyover.make(outing)
                if !Task.isCancelled { (mine, flyover) = (nil, new) }
            }
        }
    }

    private func map(_ route: [[RouteTrack.Place]]) -> some View {
        MapCanvas(
            lines: [MapCanvas.Line(parts: route, color: Theme.paper, width: 8), MapCanvas.Line(parts: route, color: Theme.route)],
            isInteractive: false, insets: EdgeInsets(top: 60, leading: 12, bottom: 24, trailing: 12)
        )
        .accessibilityHidden(true)
    }

    private func details(_ outing: SharedOuting) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Avatar(outing.by.name)
                Text(outing.by.name)
                if let date = outing.date { Text(date.label).foregroundStyle(Theme.muted) }
            }
            .accessibilityElement(children: .combine)
            Text(outing.title(format)).font(Theme.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
            if outing.trail != nil, let meters = outing.meters { Figure(icon: "route", label: "Distance", value: format.distance(meters)) }
            OutingFigures(outing: outing, format: format)
            if let trail = outing.trail { TrailProfile(heights: trail.heights, format: format) }
            compared(outing)
            if !outing.bests.isEmpty { bests(outing) }
        }
        .foregroundStyle(Theme.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
    }

    /// Both times over the whole trail.
    @ViewBuilder private func compared(_ outing: SharedOuting) -> some View {
        if let theirs = outing.trailTime {
            let longest = max(theirs, mine?.seconds ?? 0)
            VStack(alignment: .leading, spacing: 12) {
                SectionWord(icon: "trophy", word: "Whole trail")
                bar(outing.by.name, theirs, of: longest)
                if let mine { bar("You", mine.seconds, of: longest, isMe: true) }
            }
        }
    }

    private func bar(_ name: String, _ seconds: Double, of longest: Double, isMe: Bool = false) -> some View {
        HStack(spacing: 12) {
            Avatar(name, isMe: isMe)
            Meter(share: seconds / max(longest, 1))
            // Measured between two places on the trail, and scaled.
            Text("~" + format.duration(seconds)).monospacedDigit().fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("about " + format.spokenDuration(seconds))
    }

    private func bests(_ outing: SharedOuting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionWord(icon: "timer", word: "Best")
            ForEach(outing.bests.filter { BestEffort.mainDistances.contains($0.meters) }, id: \.meters) { best in
                HStack {
                    Text(format.recordDistance(best.meters)).foregroundStyle(Theme.muted)
                    Spacer()
                    Text((best.isRace ? "" : "~") + format.duration(best.seconds))
                }
                .monospacedDigit()
                .frame(minHeight: 40)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(format.recordDistance(best.meters))
                .accessibilityValue((best.isRace ? "" : "about ") + format.spokenDuration(best.seconds))
            }
        }
    }
}

/// The owner's best time over a whole trail, and the hike it is from.
struct OwnTrailTime: Equatable, Sendable {
    let hike: HealthRun
    let seconds: Double
}

extension HistoryModel {
    /// Nil when no hike went all the way.
    func bestTime(on trail: Trail, by hikes: HikesModel) async -> OwnTrailTime? {
        let own = hikes.hikes(along: trail, in: history)
        return own.isEmpty ? nil : await bestTime(on: trail, of: own)
    }
}
