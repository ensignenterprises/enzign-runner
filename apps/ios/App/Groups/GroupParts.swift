import CoreImage.CIFilterBuiltins
import RunnerCore
import SwiftUI

/// Opens a group from the first pages, with the owner's rank this month.
struct GroupRow: View {
    let group: GroupState
    let activity: Activity
    let mine: [SharedOuting]
    var problem: GroupProblem?
    /// How many wait for the owner to let them in.
    var waiting = 0

    var body: some View {
        let rank = Leaderboard(of: group, mine: mine, activity, by: .distance, in: .thisMonth).rank(of: group.me)
        NavigationLink(value: Page.group(group.id, activity)) {
            HStack(spacing: 12) {
                Icon("users")
                Text(group.title).font(Theme.serif(.title3)).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: -6) { ForEach(group.others.prefix(3)) { Avatar($0.name, size: 24) } }
                if !group.isIn {
                    Icon("hourglass", size: 16).foregroundStyle(Theme.muted)
                } else if problem != nil {
                    Icon("triangle-alert", size: 16)
                } else if waiting > 0 {
                    Figure(icon: "user-plus", label: "Waiting", value: "\(waiting)")
                } else if let rank, !group.others.isEmpty {
                    Figure(icon: "trophy", label: "Rank this month", value: "\(rank)/\(group.members.count)")
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 52)
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.line) }
            .contentShape(.rect)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(group.title)
            .accessibilityValue(!group.isIn ? "Waiting for the host" : problem != nil ? "Problem" : waiting > 0 ? "\(waiting) waiting to join" : rank.map { "Rank \($0) of \(group.members.count) this month" } ?? "")
            .accessibilityIdentifier("group")
        }
        .buttonStyle(.plain)
    }
}

extension GroupState {
    /// The name comes with the first look at the group.
    var title: String { name.isEmpty ? "Group" : name }
}

extension Leaderboard {
    /// The owner's own count like everybody else's: only what somebody here has,
    /// and with the numbers they have.
    init(of group: GroupState, mine: [SharedOuting], _ activity: Activity, by kind: Kind, in span: Span) {
        self.init(group.outings + group.shared(mine), of: group.members.map(\.id), activity, by: kind, in: span)
    }
}

extension Leaderboard.Span {
    private static var today: DateComponents { Calendar(identifier: .gregorian).dateComponents([.year, .month], from: .now) }
    static var thisMonth: Self { .month(today.year ?? 0, today.month ?? 0) }
    static var thisYear: Self { .year(today.year ?? 0) }
}

/// A code for the camera of another phone.
struct QRCode: View {
    let text: String

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(16)
                // Cameras need dark on light, whatever the theme.
                .background(.white, in: .rect(cornerRadius: 12))
                .accessibilityElement()
                .accessibilityLabel("Invite code")
        }
    }

    private var image: CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        guard let code = filter.outputImage else { return nil }
        return CIContext().createCGImage(code, from: code.extent)
    }
}

/// A field for a name, as on the page for sending.
struct NameField: View {
    let label: String
    @Binding var text: String
    @FocusState private var isTyping: Bool

    var body: some View {
        TextField(label, text: $text)
            .focused($isTyping)
            .submitLabel(.done)
            .font(.title3)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(Theme.surface, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).stroke(isTyping ? Theme.muted : Theme.lineStrong) }
    }
}
