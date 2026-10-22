import SwiftUI
import Charts
import WattsUpCore

struct PowerChartView: View {
    let points: [SamplePoint]

    var body: some View {
        if points.isEmpty {
            ContentUnavailableView(
                "No Data",
                systemImage: "chart.dashed",
                description: Text("Waiting for power samples from the daemon…")
            )
        } else {
            chart
        }
    }

    private var chart: some View {
        Chart {
            // Area fill
            ForEach(points) { point in
                AreaMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Power", point.totalW)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [.accentColor.opacity(0.3), .accentColor.opacity(0.02)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
            }

            // Line
            ForEach(points) { point in
                LineMark(
                    x: .value("Time", point.timestamp),
                    y: .value("Power", point.totalW)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 1.5))
            }

            // Average reference line
            RuleMark(y: .value("Avg", stats.avgW))
                .foregroundStyle(.secondary.opacity(0.5))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .annotation(position: .topTrailing, alignment: .trailing) {
                    Text("avg \(DataService.formatW(stats.avgW))W")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.background.opacity(0.8), in: Capsule())
                }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel {
                    if let w = value.as(Double.self) {
                        Text("\(Int(w))W")
                            .font(.system(size: 9))
                    }
                }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisGridLine().foregroundStyle(.quaternary)
                AxisValueLabel(format: .dateTime.hour().minute(), centered: true)
                    .font(.system(size: 9))
            }
        }
        .chartYScale(domain: yDomain)
    }

    /// Single pass over the series. Recomputing per-attribute inside the `Chart`
    /// builder re-scans the data on every layout pass.
    private var stats: ChartStats { ChartStats(of: points) }

    /// Y-axis domain with a little headroom above the max value.
    private var yDomain: ClosedRange<Double> {
        let padding = max((stats.maxW - stats.minW) * 0.15, 0.5)
        return 0...(stats.maxW + padding)
    }
}

/// Summary of a rendered chart series.
struct ChartStats {
    let avgW: Double
    let minW: Double
    let maxW: Double
    let count: Int

    init(of points: [SamplePoint]) {
        guard let first = points.first else {
            self.avgW = 0; self.minW = 0; self.maxW = 0; self.count = 0
            return
        }
        var sum = 0.0, lo = first.totalW, hi = first.totalW
        for p in points {
            sum += p.totalW
            if p.totalW < lo { lo = p.totalW }
            if p.totalW > hi { hi = p.totalW }
        }
        self.avgW = sum / Double(points.count)
        self.minW = lo
        self.maxW = hi
        self.count = points.count
    }
}

// MARK: - Mini sparkline for widget

struct SparklineView: View {
    let samples: [PowerSample]
    var height: CGFloat = 30

    var body: some View {
        Chart(samples) { sample in
            LineMark(
                x: .value("t", sample.timestamp),
                y: .value("W", sample.totalSoCPowerW)
            )
            .interpolationMethod(.monotone)
            .foregroundStyle(Color.accentColor)
            .lineStyle(StrokeStyle(lineWidth: 1.2))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: height)
    }
}
