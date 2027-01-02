import RunnerCore
import SwiftUI

/// Who did the most, and what everybody did lately.
struct GroupView: View {
    let id: UUID
    let groups: GroupsModel
    let friends: FriendsModel
    let trails: TrailsModel
    let sync: () async -> Void
    @State private var activity: Activity
    @State private var kind = Leaderboard.Kind.distance
    @State private var period = Period.month
    private let format = RunFormat.current

    init(id: UUID, activity: Activity, groups: GroupsModel, friends: FriendsModel, trails: TrailsModel, sync: @escaping () async -> Void) {
        (self.id, self.groups, self.friends, self.trails, self.sync) = (id, groups, friends, trails, sync)
        _activity = State(initialValue: activity)
    }

    var body: some View {
        Group {
            if let group = groups.group(id) {
                if group.isIn { page(group) } else { waiting(group) }
            } else {
                NothingHere(icon: "users", text: "Not there anymore")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let group = groups.group(id) {
                if group.isIn {
                    RoundBarItem {
                        NavigationLink(value: Page.groupShare(id)) { SquareIcon(icon: "sliders-horizontal", isOn: true) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("What I share")
                    }
                }
                RoundBarItem {
                    NavigationLink(value: Page.groupPeople(id)) { SquareIcon(icon: group.isHost ? "user-plus" : "users", isOn: true) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("People")
                }
            }
        }
        .task { await sync() }
    }

    /// Asks again now and then, so the page changes when the host says yes.
    private func waiting(_ group: GroupState) -> some View {
        VStack(spacing: 16) {
            Icon("hourglass", size: 64)
            Text("Waiting for the host")
            if let problem = groups.problems[id] { Text(problem.text).font(.subheadline) }
        }
        .foregroundStyle(Theme.muted)
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                await sync()
            }
        }
    }

    private func page(_ group: GroupState) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(group.title).font(Theme.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
                if let problem = groups.problems[id] {
                    Figure(icon: "triangle-alert", label: "Problem", value: problem.text).frame(minHeight: 44)
                }
                news(group)
                switches.padding(.vertical, 12)
                HStack {
                    SectionWord(icon: "trophy", word: spanName)
                    Spacer(minLength: 8)
                    PeriodSwitch(choices: [.month, .year, .all], period: $period)
                }
                board(group)
                SectionWord(icon: "history", word: "Recent").padding(.top, 12)
                recent(group)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .refreshable { await sync() }
    }

    /// Everybody sees who came, because they get what is shared with the group. The
    /// host also sees who waits.
    @ViewBuilder private func news(_ group: GroupState) -> some View {
        let waiting = (groups.waiting[id] ?? []).map(\.name), new = group.members.filter(\.isNew).map(\.name)
        let names = waiting.isEmpty ? new : waiting, list = names.formatted(.list(type: .and))
        if !names.isEmpty {
            NavigationLink(value: Page.groupPeople(id)) {
                HStack(spacing: 10) {
                    HStack(spacing: -6) { ForEach(Array(names.prefix(4).enumerated()), id: \.offset) { Avatar($0.element, size: 24) } }
                    Text(waiting.isEmpty ? "New: \(list)" : "\(list) \(names.count == 1 ? "wants" : "want") to join").lineLimit(2)
                    Spacer(minLength: 0)
                    Icon("chevron-right", size: 16).foregroundStyle(Theme.muted)
                }
                .foregroundStyle(Theme.ink)
                .padding(12)
                .background(Theme.surface, in: .rect(cornerRadius: 12))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
            .accessibilityIdentifier("news")
        }
    }

    private var switches: some View {
        // In one row they are too wide for the largest text.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                activities
                Spacer(minLength: 0)
                kinds
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { activities }
                HStack(spacing: 8) { kinds }
            }
        }
    }

    @ViewBuilder private var activities: some View {
        choice(Activity.run.icon, "Runs", isOn: activity == .run) { activity = .run }
        choice(Activity.hike.icon, "Hikes", isOn: activity == .hike) { activity = .hike }
    }

    @ViewBuilder private var kinds: some View {
        IconToggle(icon: "move-right", label: "Distance", isOn: kind == .distance) { kind = .distance }
        IconToggle(icon: "mountain", label: "Climb", isOn: kind == .climb) { kind = .climb }
    }

    private func choice(_ icon: String, _ name: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Chip(icon: icon, text: name, isOn: isOn) }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var span: Leaderboard.Span {
        switch period {
        case .year: .thisYear
        case .all: .all
        default: .thisMonth
        }
    }

    private var spanName: String {
        switch period {
        case .year: Date.now.formatted(.dateTime.year())
        case .all: "All"
        default: Date.now.formatted(.dateTime.month(.wide))
        }
    }

    private func board(_ group: GroupState) -> some View {
        let board = Leaderboard(of: group, mine: friends.book.sentOutings, activity, by: kind, in: span)
        return VStack(spacing: 0) {
            ForEach(board.places) { place in
                let isMe = place.id == group.me, value = kind == .distance ? format.total(place.amount) : format.height(place.amount)
                NavigationLink(value: Page.groupMember(id, place.id, activity)) {
                    RankRow(
                        rank: place.rank, name: isMe ? "You" : group.member(place.id)?.name ?? "", isMe: isMe, value: value, spoken: value,
                        share: place.share
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func recent(_ group: GroupState) -> some View {
        let outings = group.outings.filter { $0.activity == activity }.prefix(40)
        if outings.isEmpty { NothingHere(icon: activity.icon, text: "Nothing yet") }
        ForEach(outings, id: \.key) { outing in
            NavigationLink(value: Page.friend(outing.key, in: id)) {
                OutingRow(outing: outing, saved: outing.trail.flatMap { trails.saved($0.id) }, format: format)
            }
            .buttonStyle(.plain)
        }
        if outings.contains(where: { $0.trail != nil }) { MapCredit().frame(maxWidth: .infinity).padding(.top, 12) }
    }
}
