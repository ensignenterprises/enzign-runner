import RunnerCore
import SwiftUI

/// One route or hill in the list below the map. It never loads a map.
struct PlaceRow: View {
    let place: MyPlace
    /// The outline would show the ends that are hidden above the list.
    let hidesEnds: Bool
    let format: RunFormat
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        // Both columns are too wide for the largest text.
        let isStacked = textSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
        HStack(spacing: 12) {
            Group {
                if let outline = place.outline, !hidesEnds {
                    RouteView(shape: outline)
                } else {
                    Icon(place.icon, size: 24)
                }
            }
            .foregroundStyle(Theme.muted)
            .frame(width: 44, height: 44)
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.title(format)).font(Theme.serif(.title3)).lineLimit(2)
                    if !details.isEmpty { Text(details).foregroundStyle(Theme.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: isStacked ? .leading : .trailing, spacing: 2) {
                    Figure(icon: "hash", label: "Attempts", value: "\(place.attempts.count)")
                    Figure(icon: "trophy", label: "Best", value: place.time(place.attempts.best.time, format))
                }
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(place.isHill ? "Hill" : "Route"), \(place.title(format))")
        .accessibilityValue(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("place")
    }

    /// The distance when the title is a name, and how a hill goes up.
    private var details: String {
        var parts = place.name == nil ? [] : [place.distance(format)]
        if case .hill(let hill) = place { parts += [format.height(hill.climb), format.percent(hill.grade)] }
        return parts.joined(separator: "  ")
    }

    private var spoken: String {
        let best = "best \(place.spokenTime(place.attempts.best.time, format))"
        return ([details, "attempts: \(place.attempts.count)", best]).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
