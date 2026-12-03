import Charts
import SwiftUI
import WattsUpCore

private let hardwareDomains = ["CPU", "GPU", "ANE", "DRAM", "Other"]
private let allDomains = hardwareDomains + ["Platform"]

struct KPIMetricStrip: View {
    let data: DashboardSnapshot
    let settings: SettingsState
    let words: Words
    let theme: DashboardTheme

    var body: some View {
        let stats = data.stats
        let energy = settings.displayEnergy(stats)
        let coverage = min(1, stats.activeSeconds / max(1, data.end.timeIntervalSince(data.start)))
        HStack(spacing: 0) {
            cell(words("Avg power", "平均功率"), stats.activeSeconds > 0 ? formatPower(settings.displayPower(stats.averageW)) : "—",
                 words("Peak ", "峰值 ") + formatPower(settings.displayPower(stats.maxW ?? 0)))
            divider
            cell(words("Energy", "累计电量"), String(format: "%.2f Wh", energy),
                 String(format: "%.4f kWh", energy / 1000))
            divider
            cell(words("Energy cost", "估算电费"), money(energy, settings),
                 settings.currency + String(format: "%.2f / kWh", settings.rate), color: theme.green)
            divider
            cell(words("Coverage", "监测覆盖"), coverage.formatted(.percent.precision(.fractionLength(1))),
                 stats.gapCount.formatted() + words(stats.gapCount == 1 ? " gap" : " gaps", " 次中断"))
        }
        .frame(height: 68)
        .dashboardCard(theme)
    }

    private var divider: some View { Rectangle().fill(theme.stroke).frame(width: 1) }

    private func cell(_ title: String, _ value: String, _ detail: String, color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }
}

struct UnifiedPowerCard: View {
    let data: DashboardSnapshot
    let range: PowerRange
    let calendar: Calendar
    let dashboard: DashboardState
    let settings: SettingsState
    let words: Words
    let theme: DashboardTheme

    private var domains: [String] {
        let measured = data.stats.energy.other > 0 ? hardwareDomains : Array(hardwareDomains.dropLast())
        return settings.basis == .wall ? measured + ["Platform"] : measured
    }

    private var unit: String {
        switch dashboard.metric {
        case .power: "W"
        case .energy: "Wh"
        case .cost: settings.currency
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SegmentedControl(options: BarMetric.allCases, selection: dashboard.metric, theme: theme,
                                 label: metricName) { dashboard.metric = $0 }
                Spacer(minLength: 4)
                SegmentedControl(options: BarGrouping.allCases, selection: dashboard.grouping, theme: theme,
                                 label: { $0 == .hardware ? words("Hardware", "硬件分项") : words("By time", "时段分布") }) {
                    dashboard.grouping = $0
                }
            }
            barChart
            if dashboard.grouping == .hardware {
                let total = settings.displayEnergy(data.stats)
                ForEach(domains, id: \.self) { domain in
                    let bucket = data.stats
                    let energy = domainEnergy(domain, bucket)
                    let value = metricValue(energy, seconds: bucket.activeSeconds)
                    ComponentBreakdownRow(name: domainName(domain, words), icon: domainIcon(domain),
                        value: metricText(value), fraction: total > 0 ? energy / total : 0,
                        available: energy > 0 || domain != "DRAM",
                        description: String(format: "%.2f Wh  ·  %@", energy, money(energy, settings)),
                        color: theme.color(domain), theme: theme, words: words)
                }
            } else {
                let sections = data.timeBands
                let total = settings.displayEnergy(data.stats)
                ForEach(sections.indices, id: \.self) { index in
                    let bucket = sections[index]
                    let energy = settings.displayEnergy(bucket)
                    let hourLabels = ["00:00–06:00", "06:00–12:00", "12:00–18:00", "18:00–00:00"]
                    ComponentBreakdownRow(name: hourLabels[index], icon: "clock",
                        value: metricText(metricValue(energy, seconds: bucket.activeSeconds)),
                        fraction: total > 0 ? energy / total : 0, available: bucket.sampleCount > 0,
                        description: String(format: "%.2f Wh  ·  %@", energy, money(energy, settings)),
                        color: theme.accent, theme: theme, words: words)
                }
            }
        }
        .padding(11).dashboardCard(theme)
    }

    private var barChart: some View {
        let split = dashboard.grouping == .hardware
        return Chart(data.bars) { item in
            if split {
                ForEach(domains, id: \.self) { domain in
                    BarMark(x: .value("Time", item.start, unit: chartUnit, calendar: calendar),
                            y: .value(unit, metricValue(domainEnergy(domain, item.bucket), seconds: item.bucket.activeSeconds)))
                        .foregroundStyle(by: .value("Domain", domain))
                }
            } else {
                BarMark(x: .value("Time", item.start, unit: chartUnit, calendar: calendar),
                        y: .value(unit, metricValue(settings.displayEnergy(item.bucket), seconds: item.bucket.activeSeconds)))
                    .foregroundStyle(theme.accent.gradient)
                    .cornerRadius(2)
            }
        }
        .chartLegend(.hidden)
        .chartForegroundStyleScale(domain: allDomains, range: allDomains.map(theme.color))
        .chartXScale(domain: chartDomain(data, range, calendar: calendar))
        .chartXAxis { timeAxis(range, calendar: calendar, locale: words.locale) }
        .chartYAxis { powerAxis(unit) }
        .frame(height: 92)
        .accessibilityLabel(words("Power over time", "用电趋势"))
    }

    private var chartUnit: Calendar.Component {
        switch range {
        case .hour: .minute
        case .today, .week: .hour
        case .month, .all: .day
        }
    }

    private func domainEnergy(_ domain: String, _ bucket: PowerBucket) -> Double {
        if domain == "Platform" {
            return max(0, settings.displayEnergy(bucket) - bucket.energyWh)
        }
        return bucket.energy.breakdown[domain, default: 0]
    }

    private func metricValue(_ energy: Double, seconds: Double) -> Double {
        switch dashboard.metric {
        case .power: seconds > 0 ? energy * 3600 / seconds : 0
        case .energy: energy
        case .cost: energy / 1000 * settings.rate
        }
    }

    private func metricName(_ metric: BarMetric) -> String {
        switch metric {
        case .power: words("Power", "功率")
        case .energy: words("Energy", "电量")
        case .cost: words("Cost", "电费")
        }
    }

    private func metricText(_ value: Double) -> String {
        switch dashboard.metric {
        case .power: formatPower(value)
        case .energy: String(format: "%.2f Wh", value)
        case .cost: settings.currency + String(format: "%.3f", value)
        }
    }
}

private struct ComponentBreakdownRow: View {
    let name: String
    let icon: String
    let value: String
    let fraction: Double
    let available: Bool
    let description: String
    let color: Color
    let theme: DashboardTheme
    let words: Words

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 7, height: 7)
                Image(systemName: icon).frame(width: 15).foregroundStyle(.secondary)
                Text(name)
                Spacer()
                Text(available ? value : "—").monospacedDigit()
            }
            .font(.system(size: 12, weight: .semibold))
            GeometryReader { proxy in
                Capsule().fill(theme.track).overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: proxy.size.width * min(1, max(0, fraction)))
                }
            }
            .frame(height: 3)
            Text(available ? "\(fraction.formatted(.percent.precision(.fractionLength(1))))  ·  \(description)"
                 : words("No reading in this range", "此区间无读数"))
                .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

struct DetailTrendView: View {
    let data: DashboardSnapshot
    let range: PowerRange
    let calendar: Calendar
    let dashboard: DashboardState
    let settings: SettingsState
    let words: Words
    let theme: DashboardTheme
    var previewSelection: Date?
    @State private var selection: Date?

    var body: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(words("Power waveform", "功率波形")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Menu {
                        Button(words("Total", "总功率")) { dashboard.detailDomain = nil }
                        ForEach(hardwareDomains, id: \.self) { domain in
                            Button(domainName(domain, words)) { dashboard.detailDomain = domain }
                        }
                    } label: {
                        Text(dashboard.detailDomain.map { domainName($0, words) } ?? words("Total", "总功率"))
                            .font(.caption)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                waveform
                HStack {
                    stat(words("Sample min", "采样最低"), data.stats.minW)
                    stat(words("Weighted avg", "时间加权均值"), data.stats.activeSeconds > 0 ? data.stats.averageW : nil)
                    stat(words("Sample peak", "采样峰值"), data.stats.maxW)
                }
                if dashboard.detailDomain != nil {
                    Text(words("Statistics refer to total power.", "此处统计为总功率。"))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(11).dashboardCard(theme)
            HourlyHeatmapView(buckets: data.heatmap, settings: settings, words: words, theme: theme)
        }
        .onChange(of: range) { selection = nil }
        .onHover { if !$0 { selection = nil } }
    }

    private var waveform: some View {
        let selected = (selection ?? previewSelection).flatMap { date in
            data.trend.min { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
        }
        let tint = dashboard.detailDomain.map(theme.color) ?? theme.accent
        return Chart {
            ForEach(data.trend) { item in
                AreaMark(x: .value("Time", item.start), y: .value("Watts", value(item.bucket)),
                         series: .value("Segment", item.segment), stacking: .unstacked)
                    .foregroundStyle(tint.opacity(0.16))
                    .interpolationMethod(.linear)
                LineMark(x: .value("Time", item.start), y: .value("Watts", value(item.bucket)),
                         series: .value("Segment", item.segment))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .interpolationMethod(.linear)
            }
            if let selected {
                RuleMark(x: .value("Time", selected.start))
                    .foregroundStyle(tint.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text(formatPower(value(selected.bucket)))
                            .font(.caption.monospacedDigit()).padding(5).dashboardCard(theme)
                    }
                PointMark(x: .value("Time", selected.start), y: .value("Watts", value(selected.bucket)))
                    .foregroundStyle(tint).symbolSize(24)
            }
        }
        .chartXSelection(value: $selection)
        .chartOverlay { chart in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { hover in
                        switch hover {
                        case .active(let location):
                            guard let anchor = chart.plotFrame else { return }
                            let plot = geometry[anchor]
                            selection = plot.contains(location) ? chart.value(atX: location.x - plot.minX) : nil
                        case .ended:
                            selection = nil
                        }
                    }
            }
        }
        .chartXScale(domain: chartDomain(data, range, calendar: calendar))
        .chartXAxis { timeAxis(range, calendar: calendar, locale: words.locale) }
        .chartYAxis { powerAxis("W") }
        .frame(height: 143)
    }

    private func value(_ bucket: PowerBucket) -> Double {
        if let domain = dashboard.detailDomain {
            return bucket.activeSeconds > 0 ? bucket.energy.breakdown[domain, default: 0] * 3600 / bucket.activeSeconds : 0
        }
        return bucket.activeSeconds > 0 ? settings.displayPower(bucket.averageW) : 0
    }

    private func stat(_ label: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(value.map { formatPower(settings.displayPower($0)) } ?? "—")
                .font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct HourlyHeatmapView: View {
    let buckets: [PowerBucket]
    let settings: SettingsState
    let words: Words
    let theme: DashboardTheme

    var body: some View {
        let weights = buckets.map { $0.activeSeconds > 0 ? settings.displayPower($0.averageW) : 0 }
        let top = weights.max() ?? 0
        let labels = words.chinese ? ["一", "二", "三", "四", "五", "六", "日"] : ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(words("Weekly power rhythm", "每周用电时段")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(words("Past 28 days", "近 28 天")).font(.caption2).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(labels, id: \.self) { day in
                        Text(day).font(.system(size: 9)).frame(height: 9)
                    }
                }
                VStack(spacing: 5) {
                    Canvas { context, size in
                        let width = size.width / 24
                        for index in weights.indices {
                            let rect = CGRect(x: Double(index % 24) * width, y: Double(index / 24) * 12,
                                              width: max(1, width - 2), height: 9)
                            let color = weights[index] > 0 && top > 0 ?
                                theme.accent.opacity(0.23 + 0.77 * weights[index] / top) : theme.track
                            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(color))
                        }
                    }
                    .frame(height: 81)
                    .accessibilityLabel(words("Average power by weekday and hour. Darker cells have no readings.", "按星期和小时汇总平均功率。暗色格无读数。"))
                    HStack {
                        ForEach(["00", "06", "12", "18", "23"], id: \.self) { hour in
                            Text(hour).frame(maxWidth: .infinity, alignment: hour == "23" ? .trailing : .leading)
                        }
                    }.font(.system(size: 9)).monospacedDigit()
                }
            }
            .foregroundStyle(.secondary)
        }
        .padding(11).dashboardCard(theme)
    }
}

private func chartDomain(_ data: DashboardSnapshot, _ range: PowerRange, calendar: Calendar) -> ClosedRange<Date> {
    let end: Date
    switch range {
    case .hour: end = data.start.addingTimeInterval(3660)
    case .today: end = calendar.date(byAdding: .day, value: 1, to: data.start) ?? data.end
    case .week: end = calendar.date(byAdding: .day, value: 7, to: data.start) ?? data.end
    case .month, .all: end = calendar.dateInterval(of: .day, for: data.end)?.end ?? data.end
    }
    return data.start...max(end, data.start.addingTimeInterval(60))
}

@AxisContentBuilder private func timeAxis(_ range: PowerRange, calendar: Calendar, locale: Locale) -> some AxisContent {
    let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    switch range {
    case .hour, .today:
        AxisMarks(values: range == .today ? .stride(by: .hour, count: 4, calendar: calendar) :
                    .stride(by: .minute, count: 15, calendar: calendar)) { tick in
            AxisTick()
            AxisValueLabel {
                if let date = tick.as(Date.self) {
                    let time = calendar.dateComponents([.hour, .minute], from: date)
                    Text(String(format: "%02d:%02d", time.hour ?? 0, time.minute ?? 0)).monospacedDigit()
                }
            }
        }
    case .week:
        AxisMarks(values: .stride(by: .day, calendar: calendar)) {
            AxisTick()
            AxisValueLabel(format: style.weekday(.abbreviated))
        }
    case .month, .all:
        AxisMarks(values: .automatic(desiredCount: 5)) {
            AxisTick()
            AxisValueLabel(format: style.month(.abbreviated).day())
        }
    }
}

@AxisContentBuilder private func powerAxis(_ unit: String) -> some AxisContent {
    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { tick in
        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7, dash: [2, 3]))
        AxisValueLabel {
            if let value = tick.as(Double.self) {
                Text(value.formatted(.number.precision(.fractionLength(0...3))) + " " + unit)
                    .font(.system(size: 9)).monospacedDigit()
            }
        }
    }
}

func formatPower(_ value: Double) -> String { String(format: "%.2f W", value) }
@MainActor func money(_ energyWh: Double, _ settings: SettingsState) -> String {
    settings.currency + String(format: "%.3f", energyWh / 1000 * settings.rate)
}

func domainName(_ domain: String, _ words: Words) -> String {
    switch domain {
    case "Platform": words("Platform + PSU", "平台与电源损耗")
    case "Other": words("Other domains", "其他硬件")
    default: domain
    }
}

private func domainIcon(_ domain: String) -> String {
    switch domain {
    case "CPU": "cpu"
    case "GPU": "square.stack.3d.up"
    case "ANE": "point.3.connected.trianglepath.dotted"
    case "DRAM": "memorychip"
    case "Platform": "powerplug"
    default: "square.grid.2x2"
    }
}
