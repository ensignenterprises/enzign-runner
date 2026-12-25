import RunnerCore
import SwiftUI

/// Recording, from getting ready to saving.
struct RecordView: View {
    let model: RecordModel
    private let format = RunFormat.current

    var body: some View {
        Group {
            switch model.phase {
            case .ready, .countdown:
                ReadyView(model: model, format: format)
            case .live:
                LiveView(model: model, format: format)
            case .interrupted, .full:
                UnsavedView(model: model, format: format)
            case .saving, .closed:
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.paper)
        .foregroundStyle(Theme.ink)
        .tint(Theme.ink)
    }
}

/// A run that needs a decision: the app was closed in the middle of it, or the
/// phone has no room for its end.
private struct UnsavedView: View {
    let model: RecordModel
    let format: RunFormat

    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            Icon("triangle-alert", size: 48).foregroundStyle(Theme.muted)
            VStack(spacing: 8) {
                BigDistance(meters: model.recorder?.distance, format: format)
                Figure(icon: "clock", label: "Time", value: format.duration(model.time))
            }
            if let problem = model.problem { ProblemView(problem: problem) }
            Spacer()
            HStack(spacing: 32) {
                DiscardButton { model.discard() }
                if model.phase == .full {
                    Button { model.save() } label: { GoldCircle(icon: "rotate-cw", size: 72) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Try again")
                } else {
                    Button { model.resumeInterrupted() } label: { GoldCircle(icon: "play", size: 72) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Resume")
                    Button { model.finishInterrupted() } label: { SideCircle(icon: "check") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Save")
                }
            }
            .padding(.bottom, 32)
        }
        .padding(.horizontal, 20)
    }
}
