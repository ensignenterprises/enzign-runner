import RunnerCore
import SwiftUI

/// Moves through a run by dragging anywhere on its elevation or the line below.
struct Scrubber: View {
    let strip: ElevationStrip?
    /// How much of the time has passed, from 0 to 1.
    let share: Double
    let spoken: String
    @Binding var isScrubbing: Bool
    let move: (Double) -> Void
    /// Resets itself when the system takes the drag away.
    @GestureState private var isHeld = false

    var body: some View {
        GeometryReader { area in
            let width = max(area.size.width, 1)
            VStack(spacing: 8) {
                if let strip { heights(strip, width: width).frame(height: 44) }
                track(width: width).frame(height: 28)
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isHeld) { _, isHeld, _ in isHeld = true }
                    .onChanged { move(min(max(Double($0.location.x / width), 0), 1)) }
            )
        }
        .frame(height: strip == nil ? 28 : 80)
        .onChange(of: isHeld) { _, isHeld in isScrubbing = isHeld }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(min(1, share + 0.05))
            case .decrement: move(max(0, share - 0.05))
            @unknown default: break
            }
        }
    }

    private func passed(_ width: CGFloat) -> CGFloat { width * CGFloat(share) }

    private func track(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Theme.lineStrong).frame(height: 3)
            Capsule().fill(Theme.ink).frame(width: passed(width), height: 3)
            Circle().fill(Theme.ink).frame(width: 14, height: 14).offset(x: passed(width) - 7)
        }
    }

    /// The same look as the elevation chart, with the part so far in ink.
    private func heights(_ strip: ElevationStrip, width: CGFloat) -> some View {
        let size = CGSize(width: width, height: 44), style = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        let line = path(strip, in: size, isArea: false)
        return ZStack(alignment: .leading) {
            path(strip, in: size, isArea: true).fill(Theme.lineStrong.opacity(0.22))
            line.stroke(Theme.lineStrong, style: style)
            line.stroke(Theme.climb, style: style).mask(alignment: .leading) { Rectangle().frame(width: passed(width)) }
        }
    }

    private func path(_ strip: ElevationStrip, in size: CGSize, isArea: Bool) -> Path {
        let width = Double(size.width), height = Double(size.height)
        return Path { path in
            for points in strip.lines {
                // Inset by the line's width, so the top and bottom aren't cut.
                var line = points.map { CGPoint(x: $0.x * width, y: 2 + $0.y * (height - 4)) }
                if isArea, let first = points.first, let last = points.last {
                    line.insert(CGPoint(x: first.x * width, y: height), at: 0)
                    line.append(CGPoint(x: last.x * width, y: height))
                }
                path.addLines(line)
            }
        }
    }
}
