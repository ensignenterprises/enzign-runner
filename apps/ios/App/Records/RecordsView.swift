import RunnerCore
import SwiftUI

/// The fastest time over each distance, and the longest and highest outings.
/// Runs and hikes each have their own.
struct RecordsView: View {
    let model: HistoryModel
    let friends: FriendsModel
    @Environment(GroupsModel.self) private var groups
    @State private var chosen: Activity
    @State private var showsFriends = true
    @State private var showsRejected = false
    private let format = RunFormat.current

    init(_ activity: Activity, model: HistoryModel, friends: FriendsModel) {
        (self.model, self.friends) = (model, friends)
        _chosen = State(initialValue: activity)
    }

    var body: some View {
        let kinds = Activity.allCases.filter { kind in model.history.runs.contains { $0.activity == kind } }
        let activity = kinds.first { $0 == chosen } ?? kinds.first ?? chosen
        let records = activity == .hike ? model.hikeRecords : model.records
        let more = groups.outings
        let hasFriends = BestEffort.distances.contains { !friends.book.times(over: $0, activity, and: more).isEmpty }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if kinds.count > 1 { activitySwitch(activity) }
                if hasFriends, showsFriends {
                    FriendRecords(activity: activity, records: records, history: model, friends: friends, more: more, format: format)
                } else {
                    ForEach(records.distances, id: \.self) { distance in
                        if let record = records.best(distance, count: 1).first, let run = model.history.run(record.run) {
                            row(record, of: run)
                        }
                    }
                    rejected(activity == .hike ? model.rejectedHikes : model.rejected)
                }
                Theme.line.frame(height: 1).padding(.vertical, 12)
                biggest(activity)
                overall(activity)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("Records")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasFriends {
                RoundBarItem { MapToggle(icon: "users", label: "Friends", isOn: showsFriends) { showsFriends.toggle() } }
            }
        }
    }

    private func activitySwitch(_ activity: Activity) -> some View {
        HStack(spacing: 8) {
            IconToggle(icon: "route", label: "Runs", isOn: activity == .run) { chosen = .run }
            IconToggle(icon: "footprints", label: "Hikes", isOn: activity == .hike) { chosen = .hike }
        }
        .padding(.bottom, 8)
    }

    private func row(_ record: Records.Record, of run: HealthRun) -> some View {
        let effort = record.effort, isRace = model.isRace(run, over: effort.distance)
        let line = RecordLine(record, of: run, isRace: isRace, format: format)
        return NavigationLink(value: Page.run(run, effort: effort)) { line }
            .buttonStyle(.plain)
            .accessibilityLabel(line.name)
            .accessibilityValue(run.activity == .hike ? line.details : "\(isRace ? "Race" : "Training"), \(line.details)")
            .accessibilityIdentifier("record")
            .contextMenu {
                if run.activity == .run {
                    Button { model.mark(run, over: effort.distance, asRace: !isRace) } label: {
                        Label(isRace ? "Training" : "Race", image: isRace ? "Icons/timer" : "Icons/medal")
                    }
                }
                Button(role: .destructive) { model.reject(run, over: effort.distance) } label: {
                    Label("Wrong", image: "Icons/x")
                }
            }
    }

    // MARK: Rejected

    @ViewBuilder private func rejected(_ records: [Records.Record]) -> some View {
        if !records.isEmpty {
            IconToggle(icon: showsRejected ? "eye" : "eye-off", label: "Wrong records", isOn: showsRejected) {
                showsRejected.toggle()
            }
            .padding(.vertical, 8)
            if showsRejected {
                ForEach(records, id: \.self) { record in
                    if let run = model.history.run(record.run) { rejectedRow(record, of: run) }
                }
            }
        }
    }

    private func rejectedRow(_ record: Records.Record, of run: HealthRun) -> some View {
        var line = RecordLine(record, of: run, isRace: model.isRace(run, over: record.effort.distance), format: format)
        line.icon = "rotate-ccw"
        return Button { model.restore(run, over: record.effort.distance) } label: { line.opacity(0.7) }
            .buttonStyle(.plain)
            .accessibilityLabel("Bring back \(line.name)")
            .accessibilityValue(line.details)
            .accessibilityIdentifier("rejected")
    }

    // MARK: Biggest

    @ViewBuilder private func biggest(_ activity: Activity) -> some View {
        if let (run, meters) = model.history.longest(activity) {
            link(to: run, RecordLine(
                icon: "route", name: activity == .hike ? "Longest hike" : "Longest run", showsName: false,
                value: format.distance(meters), date: run.startedAt
            ))
        }
        if let (run, seconds) = model.history.longestTime(activity) {
            // A hike's page shows its moving time with the same icon.
            link(to: run, RecordLine(
                icon: activity == .hike ? "footprints" : "clock",
                name: activity == .hike ? "Longest moving time" : "Longest time", showsName: false,
                value: format.duration(seconds), date: run.startedAt, spokenValue: format.spokenDuration(seconds)
            ))
        }
        if let (run, meters) = model.history.mostClimb(activity) {
            link(to: run, RecordLine(
                icon: "mountain", name: "Most climbed", showsName: false, value: format.height(meters), date: run.startedAt
            ))
        }
        if let (run, meters) = model.history.highest(activity) {
            link(to: run, RecordLine(
                icon: "mountain-snow", name: "Highest point", showsName: false, value: format.height(meters), date: run.startedAt
            ))
        }
    }

    @ViewBuilder private func overall(_ activity: Activity) -> some View {
        if let (week, meters) = model.biggestWeeks[activity] {
            let line = RecordLine(
                icon: "calendar-check", name: "Biggest week", showsName: false, value: format.total(meters), date: week.start
            )
            line
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.name)
                .accessibilityValue(line.details)
        }
        if let oldest = model.history.only(activity).oldest {
            // Older runs than this can't be in the records.
            Figure(icon: "history", label: activity == .hike ? "Oldest hike" : "Oldest run", value: oldest.startedAt.formatted(Theme.fullDate))
                .font(.subheadline)
                .foregroundStyle(Theme.muted)
                .padding(.top, 16)
        }
    }

    private func link(to run: HealthRun, _ line: RecordLine) -> some View {
        NavigationLink(value: Page.run(run)) { line }
            .buttonStyle(.plain)
            .accessibilityLabel(line.name)
            .accessibilityValue(line.details)
            .accessibilityIdentifier("biggest")
    }
}

/// An icon, a number, and when it was.
private struct RecordLine: View {
    var icon: String
    var isBright = false
    let name: String
    /// False when the icon already says it. VoiceOver still reads it.
    var showsName = true
    let value: String
    var pace: String?
    let date: Date
    /// The value in words, when reading it out as it is written would be unclear.
    var spokenValue: String?
    @ScaledMetric private var nameWidth: CGFloat = 64
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // One line is too narrow for the largest text.
        let isStacked = textSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 12) {
            Icon(icon).foregroundStyle(isBright ? Theme.ink : Theme.muted)
            layout {
                if showsName {
                    Text(name).foregroundStyle(Theme.muted).frame(width: isStacked ? nil : nameWidth, alignment: .leading)
                }
                Text(value).font(Theme.serif(.title2)).frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: isStacked ? .leading : .trailing, spacing: 0) {
                    if let pace { Text(pace) }
                    Text(date, format: Theme.fullDate)
                }
                .font(.footnote)
                .foregroundStyle(Theme.muted)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
        .contentShape(.rect)
    }

    /// Everything but the name, to read aloud.
    var details: String {
        [spokenValue ?? value, pace, date.formatted(Theme.fullDate)].compactMap { $0 }.joined(separator: ", ")
    }
}

extension RecordLine {
    fileprivate init(_ record: Records.Record, of run: HealthRun, isRace: Bool, format: RunFormat) {
        let effort = record.effort
        self.init(
            icon: isRace ? "medal" : "timer", isBright: isRace, name: format.recordDistance(effort.distance),
            value: format.recordTime(effort, isRace: isRace),
            // A hike's time includes rests here, so its pace would be wrong.
            pace: run.activity == .hike ? nil : format.pace(effort.speed), date: record.startedAt,
            spokenValue: format.spokenRecordTime(effort, isRace: isRace)
        )
    }
}
