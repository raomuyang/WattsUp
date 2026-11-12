import WidgetKit
import SwiftUI
import Charts
import WattsUpCore

// MARK: - Sparkline (duplicated from app — widget is a separate target)

struct WidgetSparkline: View {
    let samples: [PowerSample]
    var height: CGFloat = 30

    var body: some View {
        Chart(samples) { sample in
            LineMark(
                x: .value("t", sample.timestamp),
                y: .value("W", sample.totalSoCPowerW)
            )
            .interpolationMethod(.monotone)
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
    let recentSamples: [PowerSample]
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
    let dataDir: URL = {
        let path = UserDefaults.standard.string(forKey: "wattsUpDataDir")
            ?? UserDefaults.standard.string(forKey: "powerMonitorDataDir")
            ?? "/Library/Application Support/WattsUp"
        return URL(fileURLWithPath: path, isDirectory: true)
    }()

    func placeholder(in context: Context) -> PowerEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (PowerEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PowerEntry>) -> Void) {
        let entry = loadEntry()
        // Refresh every 30 seconds (system may throttle)
        let nextUpdate = Date().addingTimeInterval(30)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func loadEntry() -> PowerEntry {
        let store = PowerStore(dataDir: dataDir)
        let now = Date()

        // Recent samples for sparkline (last 10 minutes)
        let recent = (try? store.readSamples(from: now.addingTimeInterval(-600), to: now)) ?? []
        let currentW = recent.last?.totalSoCPowerW ?? 0

        let s1h = try? store.computeSummary(from: now.addingTimeInterval(-3600), to: now)
        let s24h = try? store.computeSummary(from: now.addingTimeInterval(-86400), to: now)

        return PowerEntry(
            date: now,
            currentPowerW: currentW,
            recentSamples: recent,
            summary1h: s1h,
            summary24h: s24h,
            isConnected: !recent.isEmpty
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

            Text("\(entry.currentPowerW, specifier: "%.1f") W")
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
                    Text("Power")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("\(entry.currentPowerW, specifier: "%.1f") W")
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
