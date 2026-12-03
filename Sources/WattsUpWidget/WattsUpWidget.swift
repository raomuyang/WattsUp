import WidgetKit
import SwiftUI
import Charts
import WattsUpCore

// MARK: - Sparkline (duplicated from app — widget is a separate target)

struct WidgetSparkline: View {
    let samples: [SamplePoint]
    var height: CGFloat = 30

    var body: some View {
        Chart(samples) { sample in
            LineMark(
                x: .value("t", sample.timestamp),
                y: .value("W", sample.totalW)
            )
            .interpolationMethod(.linear)
            .foregroundStyle(.orange)
            .lineStyle(StrokeStyle(lineWidth: 1.2))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: height)
    }
}

// MARK: - Timeline Entry

struct PowerEntry: TimelineEntry {
    let date: Date
    let currentPowerW: Double
    let recentSamples: [SamplePoint]
    let summary1h: EnergySummary?
    let summary24h: EnergySummary?
    let isConnected: Bool

    static let placeholder = PowerEntry(
        date: Date(), currentPowerW: 0, recentSamples: [],
        summary1h: nil, summary24h: nil, isConnected: false
    )
}

// MARK: - Timeline Provider

struct PowerProvider: TimelineProvider {
    let store = PowerStore(dataDir: PowerStore.preferredDirectory)

    func placeholder(in context: Context) -> PowerEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (PowerEntry) -> Void) {
        if context.isPreview { completion(.placeholder); return }
        DispatchQueue.global(qos: .utility).async { completion(loadEntry()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PowerEntry>) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let entry = loadEntry()
            // WidgetKit controls the actual refresh cadence.
            completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(30))))
        }
    }

    private func loadEntry() -> PowerEntry {
        let now = Date()
        let interval = Double(store.configuration().intervalSeconds)
        let hour = EnergyCalculator.lastHourStart(at: now)
        let day = now.addingTimeInterval(-86400)
        let cached = store.readSummary()
        let recent: [SamplePoint]
        let oneHour: PowerBucket
        let oneDay: PowerBucket
        let end: Date
        if let cached, abs(now.timeIntervalSince(cached.generated)) <= 150 {
            recent = cached.sparkline
            oneHour = cached.lastHour
            oneDay = cached.lastDay
            end = cached.generated
        } else {
            let margin = EnergyCalculator.gapThreshold(interval: interval)
            let points = store.readPoints(from: day.addingTimeInterval(-margin), to: now)
            recent = Array(points.suffix(120))
            oneHour = EnergyCalculator.aggregate(points.drop(while: { $0.timestamp < hour.addingTimeInterval(-margin) }),
                                                  interval: interval, from: hour, through: now)
            oneDay = EnergyCalculator.aggregate(points[...], interval: interval, from: day, through: now)
            end = now
        }
        let latest = store.latestPoints(count: 1, now: now).last
        let wall = WallPowerModel()
        return PowerEntry(
            date: now, currentPowerW: latest?.totalW ?? 0, recentSamples: recent,
            summary1h: oneHour.summary(from: EnergyCalculator.lastHourStart(at: end), to: end, wall: wall),
            summary24h: oneDay.summary(from: end.addingTimeInterval(-86400), to: end, wall: wall),
            isConnected: EnergyCalculator.fresh(latest?.timestamp, now: now, interval: interval)
        )
    }
}

// MARK: - Widget

@main
struct WattsUpWidget: Widget {
    let kind = "WattsUpWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: PowerProvider()) { entry in
            WattsUpWidgetView(entry: entry)
                .containerBackground(for: .widget) { Rectangle().fill(.background) }
        }
        .configurationDisplayName("WattsUp")
        .description("Apple Silicon power consumption")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Widget Views

struct WattsUpWidgetView: View {
    let entry: PowerEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        case .systemMedium:
            mediumView
        default:
            smallView
        }
    }

    // Home screen — small
    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "bolt.fill")
                    .font(.caption2)
                    .foregroundStyle(.yellow)
                Spacer()
                if !entry.isConnected {
                    Circle().fill(.red).frame(width: 6, height: 6)
                }
            }

            Text(entry.isConnected ? String(format: "%.1f W", entry.currentPowerW) : "— W")
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()

            Spacer()

            if !entry.recentSamples.isEmpty {
                WidgetSparkline(samples: entry.recentSamples, height: 24)
            }
        }
        .padding(4)
    }

    // Home screen — medium
    private var mediumView: some View {
        HStack(spacing: 16) {
            // Left: current power
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: "bolt.fill")
                        .foregroundStyle(.yellow)
                    Text("SoC power")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text(entry.isConnected ? String(format: "%.1f W", entry.currentPowerW) : "— W")
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .monospacedDigit()

                if let s1h = entry.summary1h {
                    Text("1h: \(fmtWh(s1h.energyWh)) Wh")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            // Right: sparkline + 24h
            VStack(alignment: .leading, spacing: 4) {
                if !entry.recentSamples.isEmpty {
                    WidgetSparkline(samples: entry.recentSamples, height: 40)
                }

                if let s24h = entry.summary24h {
                    HStack(spacing: 12) {
                        miniStat("24h", "\(fmtWh(s24h.energyWh)) Wh")
                        miniStat("Avg", "\(fmtW(s24h.avgPowerW))W")
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(4)
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 8)).foregroundStyle(.tertiary)
            Text(value).font(.system(size: 10).monospacedDigit())
        }
    }

    private func fmtW(_ w: Double) -> String { String(format: "%.1f", w) }
    private func fmtWh(_ wh: Double) -> String {
        wh < 0.01 ? String(format: "%.3f", wh) :
        wh < 1     ? String(format: "%.2f", wh) :
                     String(format: "%.1f", wh)
    }
}

// Preview requires Xcode — open the project in Xcode to see widget previews.
// #Preview("Small", as: .systemSmall) { ... }
