import Charts
import RunnerCore
import SwiftUI

struct MetricChart: View {
    let series: MetricSeries
    let length: Double
    let selected: ClosedRange<Double>?
    let readout: String?
    let cursor: Double?
    /// Where a finger is right now.
    @Binding var touch: Double?

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Icon(series.metric.icon, size: 16).foregroundStyle(series.metric.tint ?? Theme.muted)
                Spacer()
                Text(readout ?? " ").font(.subheadline).monospacedDigit().foregroundStyle(Theme.ink)
            }
            chart.frame(height: 48)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(series.metric.name)
        .accessibilityValue(readout ?? "")
    }

    private var chart: some View {
        Chart {
            ForEach(series.samples) { sample in
                if series.metric == .elevation {
                    AreaMark(
                        x: .value("Distance", sample.distance),
                        yStart: .value("Lowest", series.range.lowerBound), yEnd: .value("Height", sample.value),
                        series: .value("Part", "area-\(sample.part)")
                    )
                    .foregroundStyle((series.metric.tint ?? Theme.lineStrong).opacity(0.22))
                }
                line(sample, name: "all-\(sample.part)").foregroundStyle(series.metric.tint ?? Theme.lineStrong)
            }
            if let selected {
                ForEach(series.samples.filter { selected.contains($0.distance) }) { sample in
                    line(sample, name: "selected-\(sample.part)").foregroundStyle(Theme.ink)
                }
            }
            if let cursor {
                RuleMark(x: .value("Distance", min(max(cursor, 0), length)))
                    .foregroundStyle(Theme.muted)
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: 0...max(length, 1))
        .chartYScale(domain: series.range)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .chartXSelection(value: $touch)
    }

    private func line(_ sample: MetricSeries.Sample, name: String) -> some ChartContent {
        LineMark(
            x: .value("Distance", sample.distance), y: .value(series.metric.name, sample.value),
            series: .value("Part", name)
        )
        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}
