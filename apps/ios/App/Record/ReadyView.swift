import RunnerCore
import SwiftUI

struct ReadyView: View {
    let model: RecordModel
    let format: RunFormat
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch model.access {
                case .denied:
                    problem("Location is off", action: "Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                case .approximate:
                    problem("Precise location is off", action: "Allow") { model.requestAccess() }
                case .unasked, .allowed:
                    map
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) { top }
            controls
        }
    }

    @ViewBuilder private var map: some View {
        if let saved = model.choice.map {
            TrailMap(saved: saved, fix: model.fix, isInteractive: false, insets: EdgeInsets(top: 80, leading: 12, bottom: 24, trailing: 12))
                .id(saved.folder)
                .ignoresSafeArea(edges: .top)
                .accessibilityHidden(true)
                .overlay(alignment: .bottomTrailing) { MapCredit().padding(8) }
        } else {
            appleMap
        }
    }

    private var appleMap: some View {
        MapCanvas(
            lines: model.choice.trail.map { [MapCanvas.Line(parts: [$0.places], color: Theme.route)] } ?? [],
            markers: model.fix.map { [$0.marker] } ?? [],
            camera: model.fix?.camera(meters: 1200) ?? .free,
            isInteractive: false
        )
        .ignoresSafeArea(edges: .top)
        .overlay {
            // Until there is a position, the map would show a whole country.
            if model.fix == nil { Theme.paper.overlay { ProgressView() }.ignoresSafeArea(edges: .top) }
        }
        .overlay(alignment: .bottomTrailing) { if model.choice.trail != nil { MapCredit().padding(8) } }
        .accessibilityHidden(true)
    }

    private var top: some View {
        HStack {
            MapToggle(icon: "x", label: "Close") { model.close() }
            Spacer()
            if let fix = model.fix, fix.accuracy >= 0 {
                Figure(
                    icon: model.canStart ? "locate" : "triangle-alert", label: "GPS accuracy",
                    value: "±\(format.height(fix.accuracy))"
                )
                .font(.footnote)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(Theme.paper, in: .rect(cornerRadius: 8))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var controls: some View {
        VStack(spacing: 24) {
            HStack(spacing: 8) {
                IconToggle(icon: "route", label: "Run", isOn: model.activity == .run) { model.activity = .run }
                IconToggle(icon: "footprints", label: "Hike", isOn: model.activity == .hike) { model.activity = .hike }
                Spacer()
                if let problem = model.problem { ProblemView(problem: problem) }
            }
            .disabled(isCounting)
            Group {
                if case .countdown(let left) = model.phase {
                    Text("\(left)")
                        .font(.system(size: 64, weight: .medium, design: .serif))
                        .monospacedDigit()
                        .accessibilityLabel("Starting in \(left)")
                } else {
                    Button { model.start() } label: { MainCircle(icon: "play", size: 72) }
                        .buttonStyle(.plain)
                        .disabled(!model.canStart)
                        .opacity(model.canStart ? 1 : 0.4)
                        .accessibilityLabel("Start")
                }
            }
            .frame(height: 80)
        }
        .padding(20)
    }

    private var isCounting: Bool { model.phase != .ready }

    private func problem(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        EmptyStateView(icon: "locate", action: action, text: text, perform: perform)
    }
}
