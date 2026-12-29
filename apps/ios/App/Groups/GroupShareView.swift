import RunnerCore
import SwiftUI

/// What a group gets, and what single people in it get instead.
struct GroupShareView: View {
    let id: UUID
    let groups: GroupsModel
    let sync: () async -> Void
    /// Nil for everybody.
    @State private var person: UUID?

    var body: some View {
        Group {
            if let group = groups.group(id) { page(group) } else { NothingHere(icon: "users", text: "Not there anymore") }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("What I share")
        .navigationBarTitleDisplayMode(.inline)
        // Not after every switch, because someone may change several.
        .onDisappear { Task { await sync() } }
    }

    private func page(_ group: GroupState) -> some View {
        let person = group.others.first { $0.id == self.person }?.id
        let choice = person.map(group.choice) ?? group.choice
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                people(group, person)
                Grid(alignment: .center, horizontalSpacing: 20, verticalSpacing: 0) {
                    GridRow {
                        Color.clear.frame(height: 1)
                        column(Activity.hike.icon, "Hikes")
                        column(Activity.run.icon, "Runs")
                    }
                    line("clock", "Time", choice, for: person) { $0 != nil } set: { old, isOn, activity in isOn ? old ?? .init() : nil }
                    line("map", "Map", choice, for: person) { $0?.map == true } set: { old, isOn, _ in
                        var new = old ?? .init()
                        new.setMap(isOn)
                        return new
                    }
                    line("play", "Flyover", choice, for: person) { $0?.flyover == true } set: { old, isOn, _ in
                        var new = old ?? .init()
                        new.setFlyover(isOn)
                        return new
                    }
                    line("heart-pulse", "Heart rate", choice, for: person) { $0?.heartRate == true } set: { old, isOn, _ in
                        var new = old ?? .init()
                        new.heartRate = isOn
                        return new
                    }
                }
                if let person, group.ownChoices[person] != nil {
                    Button { change { $0.choose(nil, for: person) } } label: {
                        Chip(icon: "undo-2", text: "Same as group")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Same as group")
                }
                VStack(alignment: .leading, spacing: 0) {
                    note("eye-off", "Start and finish", "Always hidden")
                    if let since = SharedOuting.date(of: group.since) { note("calendar", "Since", since.label) }
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private func people(_ group: GroupState, _ chosen: UUID?) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 16) {
                button("Group", isOn: chosen == nil, isOwn: false) { person = nil } picture: { Icon("users", size: 22) }
                ForEach(group.others) { member in
                    button(member.name, isOn: chosen == member.id, isOwn: group.ownChoices[member.id] != nil) { person = member.id } picture: {
                        Text(verbatim: member.name.prefix(1).uppercased()).font(.title3)
                    }
                }
            }
            .padding(.horizontal, 20)
            // Half of a circle's line is outside of it.
            .padding(.vertical, 1)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -20)
    }

    private func button(_ name: String, isOn: Bool, isOwn: Bool, action: @escaping () -> Void, @ViewBuilder picture: () -> some View) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                picture()
                    .foregroundStyle(isOn ? Theme.paper : Theme.muted)
                    .frame(width: 48, height: 48)
                    .background(isOn ? Theme.ink : .clear, in: .circle)
                    .overlay { Circle().stroke(isOn ? Theme.ink : Theme.lineStrong, lineWidth: 1.5) }
                HStack(spacing: 4) {
                    Text(name).lineLimit(1)
                    if isOwn { Icon("sliders-horizontal", size: 12) }
                }
                .font(.footnote)
                .foregroundStyle(isOn ? Theme.ink : Theme.muted)
            }
            .frame(minWidth: 60)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(isOwn ? "Own choice" : "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("receiver")
    }

    private func column(_ icon: String, _ name: String) -> some View {
        VStack(spacing: 2) {
            Icon(icon)
            Text(name).font(.footnote)
        }
        .foregroundStyle(Theme.muted)
        .frame(minWidth: 64)
        .accessibilityHidden(true)
    }

    /// `person` is who the page shows, which isn't the chosen one anymore once they
    /// left.
    private func line(
        _ icon: String, _ name: String, _ choice: GroupState.Choice, for person: UUID?, isOn: @escaping (ShareChoice?) -> Bool,
        set: @escaping @Sendable (ShareChoice?, Bool, Activity) -> ShareChoice?
    ) -> some View {
        GridRow {
            HStack(spacing: 12) {
                Icon(icon).foregroundStyle(Theme.muted)
                Text(name).font(.title3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            ForEach([Activity.hike, .run], id: \.self) { activity in
                Toggle(isOn: Binding { isOn(choice[activity]) } set: { new in
                    change { group in
                        var changed = person.map(group.choice) ?? group.choice
                        changed[activity] = set(changed[activity], new, activity)
                        if let person { group.choose(changed, for: person) } else { group.choice = changed }
                    }
                }) { Text("\(name), \(activity == .hike ? "hikes" : "runs")") }
                    .labelsHidden()
                    .tint(Theme.lineStrong)
            }
        }
        .frame(minHeight: 52)
    }

    private func change(_ edit: @escaping @Sendable (inout GroupState) -> Void) { Task { await groups.change(id, edit) } }

    private func note(_ icon: String, _ name: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Icon(icon)
            Text(name)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing)
        }
        .foregroundStyle(Theme.muted)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}
