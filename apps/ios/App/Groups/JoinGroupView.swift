import RunnerCore
import SwiftUI

/// Uses an invite, from a link that was opened or copied.
struct JoinGroupView: View {
    let groups: GroupsModel
    let friends: FriendsModel
    let onJoined: (UUID) -> Void
    @State private var link: String
    @State private var name: String
    @State private var isJoining = false
    @State private var problem: String?

    init(link: String?, groups: GroupsModel, friends: FriendsModel, onJoined: @escaping (UUID) -> Void) {
        (self.groups, self.friends, self.onJoined) = (groups, friends, onJoined)
        _link = State(initialValue: link ?? "")
        _name = State(initialValue: friends.book.me.name)
    }

    /// People copy the words around it, too.
    private var invite: GroupInvite? {
        link.split(whereSeparator: \.isWhitespace).lazy.compactMap { GroupInvite(String($0)) }.first
    }

    private var isReady: Bool { invite != nil && HikeFile.cleaned(name, longest: SharedOuting.longestName) != nil && !isJoining }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Icon(invite == nil ? "users" : "check", size: 64).foregroundStyle(Theme.muted)
                if invite == nil {
                    Text("Scan the code with your Camera, or paste the link").multilineTextAlignment(.center).foregroundStyle(Theme.muted)
                    PasteButton(payloadType: String.self) { words in
                        Task { @MainActor in
                            link = words.first ?? ""
                            problem = invite == nil ? "This isn't an invite" : nil
                        }
                    }
                    .tint(Theme.ink)
                    .buttonBorderShape(.capsule)
                }
                NameField(label: "Your name", text: $name)
                if let problem { Figure(icon: "triangle-alert", label: "Problem", value: problem) }
                Button { join() } label: {
                    ZStack {
                        MainCircle(icon: "check", size: 60).opacity(isReady ? 1 : 0.4)
                        if isJoining { ProgressView() }
                    }
                }
                .buttonStyle(.plain)
                .disabled(!isReady)
                .accessibilityLabel("Join")
            }
            .foregroundStyle(Theme.ink)
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("Join a group")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }

    private func join() {
        guard let invite, let name = HikeFile.cleaned(name, longest: SharedOuting.longestName) else { return }
        (isJoining, problem) = (true, nil)
        friends.call(me: name)
        Task {
            defer { isJoining = false }
            do throws(GroupProblem) { onJoined(try await groups.join(invite, as: name)) } catch { problem = error.text }
        }
    }
}
