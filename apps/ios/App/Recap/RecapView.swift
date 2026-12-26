import RunnerCore
import SwiftUI

/// Looks back on any week, month or year, and sends a picture of it.
struct RecapView: View {
    let history: HistoryModel
    let source: any RunSource
    @State private var period: Period
    /// A day in the period on screen. Nil for today.
    @State private var day: Date?

    init(_ period: Period, history: HistoryModel, source: any RunSource) {
        self.history = history
        self.source = source
        _period = State(initialValue: period)
    }

    var body: some View {
        RecapPage(
            recap: Recap(period, around: day ?? history.now, findings: history.findings, now: history.now),
            source: source, period: $period, day: $day
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .navigationTitle(Text(verbatim: ""))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Apart from `RecapView`, so a loaded outline doesn't add everything up again.
private struct RecapPage: View {
    /// The outline of one run. Nil when it can't be shown.
    private struct Drawing {
        let run: UUID
        let outline: RouteShape?
    }

    let recap: Recap
    let source: any RunSource
    @Binding var period: Period
    @Binding var day: Date?
    @State private var drawing: Drawing?
    @State private var shared: SharedPicture?
    private let format = RunFormat.current

    var body: some View {
        let run = recap.outlineRun?.id
        // Never the one of another period.
        let own = drawing.flatMap { $0.run == run ? $0 : nil }
        let picture = recap.picture(outline: own?.outline)
        // Nothing to send without runs, or before the outline is there.
        let finished = picture.count > 0 && (run == nil || own != nil) ? picture : nil
        ScrollView {
            VStack(spacing: 16) {
                controls
                RecapCard(picture: picture, format: format)
                    .clipShape(.rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.line) }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .safeAreaInset(edge: .bottom) {
            if let shared {
                SendButton(picture: shared, size: 60)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.paper)
            }
        }
        .task(id: run) {
            guard let run, drawing?.run != run else { return }
            let outline = await Self.outline(of: run, from: source)
            if !Task.isCancelled { drawing = Drawing(run: run, outline: outline) }
        }
        .onChange(of: finished, initial: true) { _, finished in
            shared = finished.flatMap { picture in
                // It looks the same whatever text size the phone uses.
                SharedPicture(RecapCard(picture: picture, format: format).frame(width: ShareCard.width).dynamicTypeSize(.large))
            }
        }
    }

    // MARK: Which period

    private var controls: some View {
        HStack(spacing: 0) {
            step(to: recap.earlier, icon: "chevron-left", label: "Earlier")
            PeriodSwitch(choices: [.week, .month, .year], period: $period).frame(maxWidth: .infinity)
            step(to: recap.later, icon: "chevron-right", label: "Later")
        }
    }

    /// To the closest period with runs.
    private func step(to next: Date?, icon: String, label: String) -> some View {
        Button { day = next } label: {
            Icon(icon)
                // A larger icon would leave its button.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(next == nil ? Theme.lineStrong : Theme.ink)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(next == nil)
        .accessibilityLabel(label)
    }

    private nonisolated static func outline(of run: UUID, from source: any RunSource) async -> RouteShape? {
        guard let recording = try? await source.routeOnly(of: run) else { return nil }
        return await RouteShape.hiddenEnds(of: recording)
    }
}
