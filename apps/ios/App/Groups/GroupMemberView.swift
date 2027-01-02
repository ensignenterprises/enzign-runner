import RunnerCore
import SwiftUI

struct GroupMemberView: View {
    let id: UUID
    let person: UUID
    let activity: Activity
    let groups: GroupsModel
    let friends: FriendsModel
    let trails: TrailsModel
    private let format = RunFormat.current

    var body: some View {
        Group {
            if let group = groups.group(id), group.isIn, let member = group.member(person) {
                let history = MemberHistory(group, member: person, activity: activity, mine: friends.book.sentOutings)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 12) {
                            Avatar(member.name, isMe: person == group.me, size: 44)
                            Text(person == group.me ? "You" : member.name).font(Theme.serif(.largeTitle))
                        }
                        Text(group.title).foregroundStyle(Theme.muted).padding(.top, 4)
                        SectionWord(icon: activity.icon, word: activity == .run ? "All shared runs" : "All shared hikes")
                            .padding(.top, 12)
                        if history.outings.isEmpty {
                            NothingHere(icon: activity.icon, text: "Nothing shared yet")
                        } else {
                            summary(history)
                            SectionWord(icon: "history", word: "History").padding(.top, 12)
                            ForEach(history.outings, id: \.key) { outing in
                                NavigationLink(value: Page.friend(outing.key, in: id)) {
                                    OutingRow(outing: outing, saved: outing.trail.flatMap { trails.saved($0.id) }, format: format)
                                }
                                .buttonStyle(.plain)
                            }
                            if history.outings.contains(where: { $0.trail != nil }) {
                                MapCredit().frame(maxWidth: .infinity).padding(.top, 12)
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
            } else {
                NothingHere(icon: "users", text: "Not there anymore")
            }
        }
        .foregroundStyle(Theme.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func summary(_ history: MemberHistory) -> some View {
        VStack(spacing: 12) {
            stat(activity.icon, activity == .run ? "Runs" : "Hikes", String(history.outings.count))
            stat("history", "Active days", String(history.days))
            if let distance = history.distance { stat("move-right", "Distance", format.total(distance)) }
            stat("clock", "Total time", format.duration(history.seconds))
            if let climb = history.climb { stat("mountain", "Total climb", format.height(climb)) }
            if let longest = history.longest {
                stat("trophy", activity == .run ? "Longest run" : "Longest hike", format.distance(longest))
            }
            if let gain = history.biggestClimb, gain > 0 { stat("trophy", "Biggest climb", format.height(gain)) }
        }
        .padding(16)
        .background(Theme.surface, in: .rect(cornerRadius: 12))
    }

    private func stat(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Icon(icon, size: 16).foregroundStyle(Theme.muted)
            Text(label).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            Text(value).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
    }
}
