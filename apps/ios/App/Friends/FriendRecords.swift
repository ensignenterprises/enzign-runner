import RunnerCore
import SwiftUI

/// The best times of the owner and their friends over one distance.
struct FriendRecords: View {
    let activity: Activity
    let records: Records
    let history: HistoryModel
    let friends: FriendsModel
    let format: RunFormat
    @State private var chosen = 5000.0

    /// One place in the list. A friend's opens what they sent.
    private struct Place: Identifiable {
        let id: UUID
        let name: String
        let isMe: Bool
        let seconds: Double
        let isRace: Bool
        let page: Page
    }

    /// Every distance that someone has a time for.
    static func distances(_ records: Records, _ friends: FriendsModel, _ activity: Activity) -> [Double] {
        BestEffort.distances.filter { records.distances.contains($0) || !friends.book.times(over: $0, activity).isEmpty }
    }

    var body: some View {
        let distances = Self.distances(records, friends, activity)
        let distance = distances.contains(chosen) ? chosen : distances.first ?? chosen
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { chips in
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(distances, id: \.self) { one in
                            Button { chosen = one } label: { Chip(icon: "route", text: format.recordDistance(one), isOn: one == distance) }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(one == distance ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
                .onAppear { chips.scrollTo(distance, anchor: .center) }
            }
            .padding(.horizontal, -20)
            .padding(.bottom, 12)
            ForEach(Array(places(over: distance).enumerated()), id: \.element.id) { index, place in
                NavigationLink(value: place.page) {
                    RankRow(
                        rank: index + 1, name: place.name, isMe: place.isMe, value: (place.isRace ? "" : "~") + format.duration(place.seconds),
                        spoken: (place.isRace ? "" : "about ") + format.spokenDuration(place.seconds)
                    )
                }
                .buttonStyle(.plain)
            }
            yours(over: distance)
        }
    }

    private func places(over distance: Double) -> [Place] {
        var places = friends.book.times(over: distance, activity).map {
            Place(id: $0.person.id, name: $0.person.name, isMe: false, seconds: $0.seconds, isRace: $0.isRace, page: .friend($0.outing))
        }
        if let best = records.best(distance, count: 1).first, let run = history.history.run(best.run) {
            places.append(Place(
                id: friends.book.me.id, name: "You", isMe: true, seconds: best.effort.time,
                isRace: history.isRace(run, over: distance), page: .run(run, effort: best.effort)
            ))
        }
        return places.sorted { ($0.seconds, $0.id.uuidString) < ($1.seconds, $1.id.uuidString) }
    }

    @ViewBuilder private func yours(over distance: Double) -> some View {
        let own = records.best(distance)
        if own.count > 1 {
            SectionWord(icon: "history", word: "Yours").padding(.top, 16)
            ForEach(own, id: \.run) { record in
                if let run = history.history.run(record.run) {
                    let isRace = history.isRace(run, over: distance)
                    NavigationLink(value: Page.run(run, effort: record.effort)) {
                        HStack {
                            Text(record.startedAt.label).foregroundStyle(Theme.muted)
                            Spacer()
                            Text(format.recordTime(record.effort, isRace: isRace))
                        }
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(record.startedAt.label)
                        .accessibilityValue(format.spokenRecordTime(record.effort, isRace: isRace))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
