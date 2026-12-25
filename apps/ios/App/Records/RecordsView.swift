import RunnerCore
import SwiftUI

/// The fastest time over each distance, and the longest and highest runs.
struct RecordsView: View {
    let model: HistoryModel
    @State private var showsRejected = false
    private let format = RunFormat.current

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.records.distances, id: \.self) { distance in
                    if let record = model.records.best(distance, count: 1).first, let run = model.history.run(record.run) {
                        row(record, of: run)
                    }
                }
                rejected
                Theme.line.frame(height: 1).padding(.vertical, 12)
                biggest
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle("Records")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ record: Records.Record, of run: HealthRun) -> some View {
        let isRace = model.choices.isRace(run), effort = record.effort
        let line = RecordLine(record, isRace: isRace, format: format)
        return NavigationLink(value: Page.run(run, effort: effort)) { line }
            .buttonStyle(.plain)
            .accessibilityLabel(line.name)
            .accessibilityValue("\(isRace ? "Race" : "Training"), \(line.details)")
            .accessibilityIdentifier("record")
            .contextMenu {
                Button { model.change { $0.mark(run, asRace: !isRace) } } label: {
                    Label(isRace ? "Training" : "Race", image: isRace ? "Icons/timer" : "Icons/medal")
                }
                Button(role: .destructive) { model.change { $0.reject(run, over: effort.distance) } } label: {
                    Label("Wrong", image: "Icons/x")
                }
            }
    }

    // MARK: Rejected

    @ViewBuilder private var rejected: some View {
        if !model.rejected.isEmpty {
            IconToggle(icon: showsRejected ? "eye" : "eye-off", label: "Wrong records", isOn: showsRejected) {
                showsRejected.toggle()
            }
            .padding(.vertical, 8)
            if showsRejected {
                ForEach(model.rejected, id: \.self) { record in
                    if let run = model.history.run(record.run) { rejectedRow(record, of: run) }
                }
            }
        }
    }

    private func rejectedRow(_ record: Records.Record, of run: HealthRun) -> some View {
        var line = RecordLine(record, isRace: model.choices.isRace(run), format: format)
        line.icon = "rotate-ccw"
        return Button { model.change { $0.restore(run, over: record.effort.distance) } } label: { line.opacity(0.7) }
            .buttonStyle(.plain)
            .accessibilityLabel("Bring back \(line.name)")
            .accessibilityValue(line.details)
            .accessibilityIdentifier("rejected")
    }

    // MARK: Biggest

    @ViewBuilder private var biggest: some View {
        if let run = model.history.longestRun, let distance = run.distance {
            link(to: run, RecordLine(
                icon: "route", name: "Longest run", showsName: false, value: format.distance(distance), date: run.startedAt
            ))
        }
        if let (run, meters) = model.history.mostClimb {
            link(to: run, RecordLine(
                icon: "mountain", name: "Most climbed", showsName: false, value: format.height(meters), date: run.startedAt
            ))
        }
        if let (week, meters) = model.history.biggestWeek() {
            let line = RecordLine(
                icon: "calendar-check", name: "Biggest week", showsName: false, value: format.total(meters), date: week.start
            )
            line
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line.name)
                .accessibilityValue(line.details)
        }
        if let oldest = model.history.oldest {
            // Older runs than this can't be in the records.
            Figure(icon: "history", label: "Oldest run", value: oldest.startedAt.formatted(RecordLine.day))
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
    }
}

/// An icon, a number, and when it was.
private struct RecordLine: View {
    static let day = Date.FormatStyle().month(.abbreviated).day().year()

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
                    Text(date, format: Self.day)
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
        [spokenValue ?? value, pace, date.formatted(Self.day)].compactMap { $0 }.joined(separator: ", ")
    }
}

extension RecordLine {
    fileprivate init(_ record: Records.Record, isRace: Bool, format: RunFormat) {
        let effort = record.effort
        self.init(
            icon: isRace ? "medal" : "timer", isBright: isRace, name: format.recordDistance(effort.distance),
            value: format.recordTime(effort, isRace: isRace), pace: format.pace(effort.speed), date: record.startedAt,
            spokenValue: format.spokenRecordTime(effort, isRace: isRace)
        )
    }
}
