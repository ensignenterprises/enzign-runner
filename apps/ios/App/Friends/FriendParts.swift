import RunnerCore
import SwiftUI

/// The first letter of someone's name. The owner's is filled.
struct Avatar: View {
    let name: String
    var isMe = false
    @ScaledMetric private var size: CGFloat

    init(_ name: String, isMe: Bool = false, size: CGFloat = 32) {
        (self.name, self.isMe) = (name, isMe)
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        Text(verbatim: name.first.map { String($0).uppercased() } ?? "?")
            .font(.system(size: size * 0.45))
            .foregroundStyle(isMe ? Theme.paper : Theme.ink)
            .frame(width: size, height: size)
            .background(isMe ? Theme.ink : Theme.paper, in: .circle)
            .overlay { Circle().stroke(Theme.ink, lineWidth: 1.5) }
            .accessibilityHidden(true)
    }
}

/// One place in a list of best times.
struct RankRow: View {
    let rank: Int
    let name: String
    let isMe: Bool
    let value: String
    /// The value in words, because "5:03" sounds like a time of day.
    let spoken: String
    var detail: String?
    /// How much it is of the first one's, from 0 to 1. Without it there is no bar.
    var share: Double?
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 32

    var body: some View {
        // The circle grows with the text, and the rest of the row is as high.
        let height = max(52, circle + 8)
        HStack(alignment: share == nil ? .center : .top, spacing: 12) {
            Text(verbatim: "\(rank)").foregroundStyle(Theme.muted).frame(minWidth: 16, minHeight: height)
            Avatar(name, isMe: isMe).frame(minHeight: height)
            // The bar begins below the name.
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).lineLimit(1)
                        if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.muted) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(value).fixedSize()
                }
                .frame(minHeight: height)
                if let share { Meter(share: share) }
            }
        }
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .padding(.bottom, share == nil ? 0 : 12)
        .padding(.horizontal, 12)
        .background(isMe ? Theme.surface : .clear, in: .rect(cornerRadius: 10))
        .padding(.horizontal, -12)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(rank), \(name)")
        .accessibilityValue([spoken, detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("rank")
    }
}

/// Opens the page with everything friends sent.
struct FriendsRow: View {
    let people: [SharedOuting.Person]

    var body: some View {
        NavigationLink(value: Page.friends) {
            HStack(spacing: 12) {
                Icon("users")
                Text("Friends").font(Theme.serif(.title3)).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: -6) { ForEach(people.prefix(4)) { Avatar($0.name, size: 24) } }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.line) }
            .contentShape(.rect)
            // Inside of the link. Around it, VoiceOver would find two.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Friends")
            .accessibilityValue("\(people.count)")
        }
        .buttonStyle(.plain)
    }
}

/// The owner's groups and friends, on the first pages.
struct FriendRows: View {
    let friends: FriendsModel
    let activity: Activity
    @Environment(GroupsModel.self) private var groups

    var body: some View {
        VStack(spacing: 8) {
            ForEach(groups.groups) { group in
                GroupRow(group: group, activity: activity, mine: friends.book.sentOutings, problem: groups.problems[group.id], waiting: groups.waiting[group.id]?.count ?? 0)
            }
            // It also has the way into a group.
            if groups.groups.isEmpty || !friends.book.outings.isEmpty { FriendsRow(people: friends.book.people) }
        }
    }
}

/// One thing to share, with a switch.
struct ShareRow: View {
    let icon: String
    let name: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                Icon(icon).foregroundStyle(Theme.muted)
                Text(name).font(.title3)
            }
        }
        .tint(Theme.lineStrong)
        .foregroundStyle(Theme.ink)
        .frame(minHeight: 52)
    }
}
