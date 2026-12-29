import RunnerCore
import SwiftUI

/// The four charts, top to bottom.
enum Metric: CaseIterable, Sendable {
    case elevation, pace, heartRate, energy

    var icon: String {
        switch self {
        case .elevation: "mountain"
        case .pace: "gauge"
        case .heartRate: "heart-pulse"
        case .energy: "flame"
        }
    }

    /// Nil for the ones that have no color of their own.
    var tint: Color? {
        switch self {
        case .elevation: Theme.climb
        case .pace: Theme.route
        case .heartRate, .energy: nil
        }
    }

    var name: String {
        switch self {
        case .elevation: "Elevation"
        case .pace: "Pace"
        case .heartRate: "Heart rate"
        case .energy: "Calories"
        }
    }

    func value(at point: ChartPoint) -> Double? {
        switch self {
        case .elevation: point.altitude
        case .pace: point.speed
        case .heartRate: point.heartRate
        case .energy: point.energyRate
        }
    }

    func text(at point: ChartPoint, format: RunFormat) -> String? {
        guard let value = value(at: point) else { return nil }
        switch self {
        case .elevation: return format.height(value)
        case .pace: return format.pace(value)
        case .heartRate: return format.heartRate(value)
        case .energy: return "\(format.energy(value))/min"
        }
    }

    /// Short enough for the ends of the map's legend.
    func shadeText(_ value: Double, format: RunFormat) -> String {
        switch self {
        case .elevation: format.height(value)
        case .pace: format.paceNumber(value) ?? "–"
        case .heartRate: "\(Int(value.rounded()))"
        case .energy: format.energy(value)
        }
    }

    func text(for stretch: Stretch, format: RunFormat) -> String? {
        switch self {
        case .elevation:
            return stretch.grade.map { grade in
                let change = grade * stretch.distance
                return (change >= 0.5 ? "+" : "") + format.height(change)
            }
        case .pace: return format.pace(stretch.speed)
        case .heartRate: return stretch.averageHeartRate.map(format.heartRate)
        case .energy:
            guard let energy = stretch.energy, stretch.time > 0 else { return nil }
            return "\(format.energy(energy / stretch.time * 60))/min"
        }
    }
}

/// One chart's line, thinned out for the screen. Missing readings split it
/// into parts, so the chart never draws across a gap.
struct MetricSeries: Sendable {
    struct Sample: Identifiable, Sendable {
        let id: Int
        let distance: Double
        let value: Double
        let part: Int
    }

    let metric: Metric
    let samples: [Sample]
    let range: ClosedRange<Double>

    /// Nil when there is nothing to draw.
    init?(_ metric: Metric, points: [ChartPoint]) {
        let step = max(1, points.count / 300)
        var samples: [Sample] = [], part = 0
        // Look at every point for gaps, and thin only what is drawn. Both ends
        // of each part stay, or a short part would disappear.
        func isMissing(_ index: Int) -> Bool {
            !points.indices.contains(index) || metric.value(at: points[index]) == nil
        }
        for (index, point) in points.enumerated() {
            guard let value = metric.value(at: point) else {
                part += 1
                continue
            }
            if index % step == 0 || isMissing(index - 1) || isMissing(index + 1) {
                samples.append(Sample(id: index, distance: point.distance, value: value, part: part))
            }
        }
        guard samples.count > 1, let low = samples.map(\.value).min(), let high = samples.map(\.value).max() else { return nil }
        self.metric = metric
        self.samples = samples
        range = low...max(high, low + 0.001)
    }
}
