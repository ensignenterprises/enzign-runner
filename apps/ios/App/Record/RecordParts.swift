import RunnerCore
import SwiftUI

extension Fix {
    var marker: MapCanvas.Marker {
        MapCanvas.Marker(id: "me", latitude: latitude, longitude: longitude, style: .dot)
    }

    func camera(meters: Double) -> MapCanvas.Camera {
        MapCanvas.Camera.at(latitude: latitude, longitude: longitude, meters: meters)
    }
}

/// A button on top of a map.
struct MapButton: View {
    let icon: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon)
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .background(Theme.paper, in: .rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).stroke(Theme.lineStrong) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Throws a run away for good, so it always asks first.
struct DiscardButton: View {
    let discard: () -> Void
    @State private var isAsking = false

    var body: some View {
        Button { isAsking = true } label: { SideCircle(icon: "trash-2") }
            .buttonStyle(.plain)
            .accessibilityLabel("Discard")
            .confirmationDialog("Discard this run?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Discard run", role: .destructive, action: discard)
            }
    }
}

/// The look of a button beside the gold one.
struct SideCircle: View {
    let icon: String
    var size: CGFloat = 60

    var body: some View {
        Icon(icon)
            .foregroundStyle(Theme.ink)
            .frame(width: size, height: size)
            .background(Theme.paper, in: .circle)
            .overlay { Circle().stroke(Theme.lineStrong) }
    }
}

struct ProblemView: View {
    let problem: RecordModel.Problem

    var body: some View { Figure(icon: "triangle-alert", label: "Problem", value: problem.text) }
}

/// Works only when held, so rain, sweat or a sleeve can't press it.
struct HoldButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 60
    let perform: () -> Void
    @State private var isHeld = false
    @State private var showsHint = false

    var body: some View {
        SideCircle(icon: icon, size: size)
            .overlay {
                Circle()
                    .trim(from: 0, to: isHeld ? 1 : 0)
                    .stroke(Theme.ink, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(isHeld ? .linear(duration: Self.seconds) : .easeOut(duration: 0.15), value: isHeld)
            }
            .overlay(alignment: .bottom) {
                if showsHint {
                    Text("Hold").font(.footnote).foregroundStyle(Theme.muted).fixedSize().offset(y: 24)
                }
            }
            .contentShape(.circle)
            .onLongPressGesture(minimumDuration: Self.seconds) {
                isHeld = false
                perform()
            } onPressingChanged: { isPressing in
                // Letting go too early shows what was missing.
                if isHeld, !isPressing { showsHint = true }
                isHeld = isPressing
            }
            .task(id: showsHint) {
                guard showsHint else { return }
                try? await Task.sleep(for: .seconds(2))
                showsHint = false
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { perform() }
    }

    private static let seconds = 0.8
}
