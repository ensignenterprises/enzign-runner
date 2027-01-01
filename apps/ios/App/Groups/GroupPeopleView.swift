import RunnerCore
import SwiftUI

/// Who is in a group, who waits, and how to bring someone.
struct GroupPeopleView: View {
    let id: UUID
    let groups: GroupsModel
    let onLeft: () -> Void
    @State private var link: String?
    @State private var isInviting = false
    @State private var leaving = false
    @State private var removing: GroupState.Member?
    @State private var isRenaming = false
    @State private var name = ""
    @State private var isRenamingMe = false
    /// The new name couldn't be saved.
    @State private var isFull = false

    var body: some View {
        Group {
            if let group = groups.group(id) { page(group) } else { NothingHere(icon: "users", text: "Not there anymore") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
        // Someone who uses the host's invite should show while the host looks here.
        .task(id: groups.group(id)?.isHost) {
            while !Task.isCancelled, groups.group(id)?.isHost == true {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { await groups.look(id) }
            }
        }
        // They were seen, once this page closes.
        .onDisappear { Task { await groups.change(id) { $0.markSeen() } } }
    }

    private func page(_ group: GroupState) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(group.title).font(Theme.serif(.largeTitle)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if group.isHost {
                        MapToggle(icon: "pencil", label: "Rename") {
                            name = group.name
                            isRenaming = true
                        }
                    }
                }
                if let problem = isFull ? .storage : groups.problems[id] { Figure(icon: "triangle-alert", label: "Problem", value: problem.text) }
                if group.isHost { invite }
                ForEach(groups.waiting[id] ?? []) { person in waiting(person) }
                SectionWord(icon: "users", word: "\(group.members.count)")
                ForEach(group.members) { member in row(member, in: group) }
                Button { leaving = true } label: {
                    HStack(spacing: 12) {
                        Icon("log-out")
                        Text(group.isHost ? "Forget group" : "Leave group")
                    }
                    .foregroundStyle(Theme.muted)
                    .frame(minHeight: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .confirmationDialog(
            group.isHost ? "Forget the group on this phone? Its server keeps running." : "Leave the group? What the others have of you stays with them.",
            isPresented: $leaving, titleVisibility: .visible
        ) {
            Button(group.isHost ? "Forget" : "Leave", role: .destructive) {
                Task { if await groups.leave(id) { onLeft() } }
            }
        }
        .confirmationDialog(
            "Remove \(removing?.name ?? "")?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { if let removing { Task { await groups.remove(removing.id, from: id) } } }
        }
        .alert("Name of the group", isPresented: $isRenaming) {
            TextField("Name", text: $name)
            Button("OK") { if let new = HikeFile.cleaned(name, longest: SharedOuting.longestName) { Task { await groups.rename(id, to: new) } } }
            Button("Cancel", role: .cancel) {}
        }
        .modifier(YourNameEditor(current: group.myName, isPresented: $isRenamingMe, isFull: $isFull))
    }

    @ViewBuilder private var invite: some View {
        if let link {
            VStack(spacing: 14) {
                QRCode(text: link).frame(maxWidth: 240)
                HStack(spacing: 16) {
                    Figure(icon: "hourglass", label: "Works for", value: "1 h")
                    ShareLink(item: "Join my group in Enzign Runner within an hour. Copy this, and paste it under Join a group. On iPhone, that is the person with a plus under Friends.\n\(link)") { SquareIcon(icon: "share", isOn: true) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Send link")
                }
            }
            .frame(maxWidth: .infinity)
        } else {
            Button {
                Task {
                    isInviting = true
                    link = await groups.invite(to: id)
                    isInviting = false
                }
            } label: {
                ZStack {
                    MainCircle(icon: "user-plus", size: 60).opacity(isInviting ? 0.4 : 1)
                    if isInviting { ProgressView() }
                }
            }
            .buttonStyle(.plain)
            .disabled(isInviting)
            .accessibilityLabel("Invite")
            .frame(maxWidth: .infinity)
        }
    }

    private func waiting(_ person: GroupClient.Waiting) -> some View {
        HStack(spacing: 12) {
            Avatar(person.name)
            Text(person.name).frame(maxWidth: .infinity, alignment: .leading)
            MapToggle(icon: "x", label: "Turn away \(person.name)") { Task { await groups.remove(person.id, from: id) } }
            MapToggle(icon: "check", label: "Let \(person.name) in") {
                Task {
                    await groups.approve(person.id, in: id)
                    // The invite was theirs.
                    link = nil
                }
            }
        }
        .frame(minHeight: 52)
    }

    private func row(_ member: GroupState.Member, in group: GroupState) -> some View {
        let isMe = member.id == group.me, called = isMe ? group.myName : member.name
        return HStack(spacing: 12) {
            Avatar(called, isMe: isMe)
            Text(called).lineLimit(1)
            if isMe { Text("You").font(.footnote).foregroundStyle(Theme.muted) }
            if member.isNew { Text("New").font(.footnote).foregroundStyle(Theme.muted) }
            Spacer(minLength: 0)
            if member.isHost { Figure(icon: "server", label: "Role", value: "Host") }
            if isMe {
                MapToggle(icon: "pencil", label: "Change your name") {
                    isRenamingMe = true
                }
            }
            if group.isHost, !isMe { MapToggle(icon: "x", label: "Remove \(member.name)") { removing = member } }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("member")
    }
}

/// Settings and People change the same name for friends and all groups.
struct YourNameEditor: ViewModifier {
    let current: String
    @Binding var isPresented: Bool
    @Binding var isFull: Bool
    @Environment(FriendsModel.self) private var friends
    @Environment(GroupsModel.self) private var groups
    @State private var draft: String?

    private var cleaned: String? {
        HikeFile.cleaned((draft ?? current).replacingOccurrences(of: "\n", with: " "), longest: SharedOuting.longestName)
    }

    func body(content: Content) -> some View {
        content.alert("Your name", isPresented: $isPresented) {
            TextField("Your name", text: Binding(get: { draft ?? current }, set: { draft = $0 }))
            Button("OK") {
                guard let name = cleaned else { return }
                isFull = !friends.call(me: name)
                if !isFull { Task { await groups.call(me: name) } }
            }
            .disabled(cleaned == nil)
            Button("Cancel", role: .cancel) {}
        } message: { Text("In all your groups, and on what you send to friends") }
        .onChange(of: isPresented) { if !isPresented { draft = nil } }
    }
}
