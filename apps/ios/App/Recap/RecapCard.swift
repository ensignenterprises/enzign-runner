import RunnerCore
import SwiftUI

/// What a week, month or year added up to. It is also the picture that gets
/// shared, so it shows only what a `RecapPicture` holds.
struct RecapCard: View {
    let picture: RecapPicture
    let format: RunFormat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if picture.activity == .hike { Icon(Activity.hike.icon, size: 24).foregroundStyle(Theme.muted) }
                Text(picture.title).font(Theme.serif(.title3)).frame(maxWidth: .infinity, alignment: .leading)
                if let outline = picture.outline {
                    RouteView(shape: outline.shape).foregroundStyle(Theme.muted).frame(width: 56, height: 56)
                }
            }
            // Keeps its height while the outline loads.
            .frame(minHeight: 56)
            VStack(alignment: .leading, spacing: 0) {
                BigDistance(meters: picture.meters, format: format, sum: picture.title, size: 72)
                if let meters = picture.previousMeters { before(meters) }
            }
            PeriodBars(
                period: picture.period, bars: picture.bars, current: picture.current, format: format, height: 120
            )
            PeriodFigures(activity: picture.activity, count: picture.count, climb: picture.climb, time: picture.time, format: format)
            if let best = picture.best { row(best) }
            Text("Enzign Runner").font(Theme.serif(.footnote)).foregroundStyle(Theme.muted).padding(.top, 4)
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
        .padding(20)
        .background(Theme.surface)
    }

    /// All of the period before. The arrow says whether this one is ahead of it.
    private func before(_ meters: Double) -> some View {
        let period = "the \(picture.period.name.lowercased()) before"
        var label = period
        if let change = picture.change {
            let then = picture.current == nil ? period : "by this point of \(period)"
            label = "\(format.total(abs(change))) \(change < 0 ? "less" : "more") than \(then)"
        }
        let value = "\(format.total(meters)) \(picture.nameOfBefore)"
        return HStack(spacing: 6) {
            Icon(picture.trend.map(format.trendIcon) ?? "history", size: 16)
            // Large text needs a second line.
            Text(value)
        }
        .monospacedDigit()
        .foregroundStyle(Theme.muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(value)")
    }

    private func row(_ best: RecapPicture.Best) -> some View {
        HStack(spacing: 6) {
            Icon(best.icon, size: 16).foregroundStyle(Theme.muted)
            Text(best.title(format)).frame(maxWidth: .infinity, alignment: .leading)
            Text(best.value(format))
        }
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Best: \(best.title(format))")
        .accessibilityValue(best.spoken(format))
        .accessibilityIdentifier("best")
    }
}

extension RecapPicture {
    fileprivate var title: String {
        switch period {
        case .week:
            // The end is midnight, which is already the next day.
            (span.start..<span.end - 1).formatted(Date.IntervalFormatStyle().month(.abbreviated).day().year())
        case .month: span.start.formatted(Date.FormatStyle().month(.wide).year())
        case .year: span.start.formatted(Date.FormatStyle().year())
        case .all: period.spoken
        }
    }

    /// Goes after a number, such as "in 2025".
    fileprivate var nameOfBefore: String {
        let day = span.start - 1
        return switch period {
        case .month: "in \(day.formatted(Date.FormatStyle().month(.wide)))"
        case .year: "in \(day.formatted(Date.FormatStyle().year()))"
        case .week, .all: "the \(period.name.lowercased()) before"
        }
    }
}
