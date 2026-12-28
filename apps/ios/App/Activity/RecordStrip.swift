import RunnerCore
import SwiftUI

/// Up to four records of runs or of hikes. The longer ones say more.
struct RecordStrip: View {
    let model: HistoryModel
    let activity: Activity
    let format: RunFormat
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let records = activity == .hike ? model.hikeRecords : model.records
        let shown = records.distances.filter { BestEffort.mainDistances.contains($0) }.suffix(4)
            .compactMap { records.best($0, count: 1).first }
        // Without any, this is still the way to the longest and highest, and to
        // bring back rejected ones.
        if !model.history.summaries.isEmpty {
            NavigationLink(value: Page.records(activity)) {
                Group {
                    if shown.isEmpty { Icon("medal").foregroundStyle(Theme.muted) } else { grid(shown) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .padding(.vertical, 8)
                .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Records")
            .accessibilityValue(shown.map(spoken).joined(separator: ", "))
        }
    }

    private func grid(_ shown: [Records.Record]) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 8, alignment: .leading), count: textSize.isAccessibilitySize ? 2 : 4
        )
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(shown, id: \.effort.distance) { record in
                VStack(alignment: .leading, spacing: 2) {
                    Text(format.recordDistance(record.effort.distance)).font(.footnote).foregroundStyle(Theme.muted)
                    Text(format.recordTime(record.effort, isRace: isRace(record)))
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
        }
    }

    private func isRace(_ record: Records.Record) -> Bool {
        model.history.run(record.run).map { model.isRace($0, over: record.effort.distance) } ?? false
    }

    private func spoken(_ record: Records.Record) -> String {
        "\(format.recordDistance(record.effort.distance)) \(format.spokenRecordTime(record.effort, isRace: isRace(record)))"
    }
}
