import RunnerCore
import SwiftUI

/// Everything friends sent, newest first.
struct FriendsView: View {
    let friends: FriendsModel
    let trails: TrailsModel
    @State private var person: UUID?
    @State private var leaving: SharedOuting.Person?
    private let format = RunFormat.current

    var body: some View {
        let people = friends.book.people, chosen = people.contains { $0.id == person } ? person : nil
        let outings = friends.book.outings.filter { chosen == nil || $0.by.id == chosen }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if people.count > 1 { row(of: people, chosen).padding(.bottom, 8) }
                ForEach(outings, id: \.key) { outing in
                    NavigationLink(value: Page.friend(outing.key)) {
                        OutingRow(outing: outing, saved: outing.trail.flatMap { trails.saved($0.id) }, format: format)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { friends.remove(outing.key) } label: { Label("Remove", image: "Icons/x") }
                        Button(role: .destructive) { leaving = outing.by } label: { Label("Remove all from \(outing.by.name)", image: "Icons/trash-2") }
                    }
                }
                if outings.isEmpty { NothingHere(icon: "users", text: "Nothing yet") }
                if outings.contains(where: { $0.trail != nil }) { MapCredit().frame(maxWidth: .infinity).padding(.top, 12) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("Friends")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            RoundBarItem {
                NavigationLink(value: Page.joinGroup(nil)) { SquareIcon(icon: "user-plus", isOn: true) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Join a group")
            }
        }
        .confirmationDialog(
            "Remove all from \(leaving?.name ?? "")?", isPresented: Binding { leaving != nil } set: { if !$0 { leaving = nil } }, titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) { if let leaving { friends.remove(person: leaving.id) } }
        }
    }

    private func row(of people: [SharedOuting.Person], _ chosen: UUID?) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(people) { one in
                    let isOn = one.id == chosen
                    Button { person = isOn ? nil : one.id } label: {
                        HStack(spacing: 8) {
                            Avatar(one.name, size: 24)
                            Text(one.name).lineLimit(1)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(isOn ? Theme.surface : .clear, in: .rect(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).stroke(isOn ? Theme.lineStrong : Theme.line) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(one.name)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -20)
        .foregroundStyle(Theme.ink)
    }
}

/// One run or hike of a friend. A clock means that only the time was sent.
struct OutingRow: View {
    let outing: SharedOuting
    let saved: SavedTrail?
    let format: RunFormat

    var body: some View {
        HStack(spacing: 12) {
            picture.frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Text(outing.title(format)).font(Theme.serif(.title3)).lineLimit(1)
                HStack(spacing: 8) {
                    Avatar(outing.by.name, size: 24)
                    if let date = outing.date { Text(date.label).foregroundStyle(Theme.muted) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(format.duration(outing.seconds))
                if outing.trail != nil, let meters = outing.meters { Text(format.distance(meters)).foregroundStyle(Theme.muted) }
            }
            .fixedSize()
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(outing.by.name), \(outing.activity == .hike ? "hike" : "run"), \(outing.title(format))")
        .accessibilityValue(format.spokenDuration(outing.seconds))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("friend outing")
    }

    @ViewBuilder private var picture: some View {
        if let trail = outing.trail {
            TrailPicture(trail: trail, saved: saved, shape: .square)
        } else {
            Theme.surface.overlay {
                if let outline = outing.outline { RouteView(shape: outline).padding(10) } else { Icon("clock", size: 24) }
            }
            .foregroundStyle(Theme.muted)
            .accessibilityHidden(true)
        }
    }
}
