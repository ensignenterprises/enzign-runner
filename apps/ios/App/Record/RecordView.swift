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
            case .interrupted:
                InterruptedView(model: model, format: format)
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

/// A run the app was closed in the middle of.
private struct InterruptedView: View {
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
            if !model.isSaved { Figure(icon: "triangle-alert", label: "Problem", value: "Storage full") }
            Spacer()
            HStack(spacing: 32) {
                HoldButton(icon: "trash-2", label: "Discard") { model.discard() }
                Button { model.resumeInterrupted() } label: { GoldCircle(icon: "play", size: 72) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Resume")
                Button { model.finishInterrupted() } label: {
                    Icon("check")
                        .frame(width: 60, height: 60)
                        .overlay { Circle().stroke(Theme.lineStrong) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save")
            }
            .padding(.bottom, 32)
        }
        .padding(.horizontal, 20)
    }
}
