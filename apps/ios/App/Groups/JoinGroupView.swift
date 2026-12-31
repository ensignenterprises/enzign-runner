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
    @Environment(\.dynamicTypeSize) private var textSize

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
                // Large text needs the room.
                if !textSize.isAccessibilitySize { Icon("users", size: 64).foregroundStyle(Theme.muted) }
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
                notice
            }
            .foregroundStyle(Theme.ink)
            .padding(20)
        }
        // Always in reach, however long the page gets.
        .safeAreaInset(edge: .bottom) { bottom }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("Join a group")
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
    }

    /// Joining starts the sharing. It says what `GroupState.Choice` begins with. Someone who
    /// comes back keeps what they chose before, so nothing here may promise that a map or
    /// heart rate is off.
    private var notice: some View {
        VStack(spacing: 12) {
            // The whole first day counts, also what was before joining.
            NoteLine(icon: "send", text: "Runs and hikes from today on go to this group automatically")
            NoteLine(icon: "footprints", text: "Hikes: results, with trail map and flyover on known trails")
            NoteLine(icon: "route", text: "Runs: results, and a map only if you turn it on")
            NoteLine(icon: "heart-pulse", text: "Heart rate only if you turn it on")
            NoteLine(icon: "sliders-horizontal", text: "Change it or turn it off in What I share")
            NoteLine(icon: "history", text: "Back again? Your old choices stay")
        }
    }

    private var bottom: some View {
        VStack(spacing: 12) {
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
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Theme.paper)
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
