import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WattsUpCore

struct LedgerEventsView: View {
    let data: DashboardSnapshot
    let calendar: Calendar
    let settings: SettingsState
    let words: Words
    let theme: DashboardTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            projection
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text(words("High-power events", "高功耗事件")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text(words("SoC telemetry", "SoC 芯片遥测")).font(.caption2).foregroundStyle(.secondary)
                }
                if data.events.isEmpty {
                    Text(words("No peaks crossed the configured threshold.", "此区间没有达到配置阈值的峰值。"))
                        .font(.caption).foregroundStyle(.secondary).padding(.vertical, 8)
                } else {
                    ForEach(data.events) { event in
                        SpikeEventRow(event: event, calendar: calendar, words: words, theme: theme)
                    }
                }
            }
            .padding(11).dashboardCard(theme)
        }
    }

    private var projection: some View {
        let month = calendar.dateInterval(of: .month, for: data.end)
        let current = data.days.filter { (month?.contains($0.start) ?? false) && $0.start <= data.end }
        let monthEnergy = current.reduce(0) { $0 + settings.displayEnergy($1.bucket) }
        let today = calendar.startOfDay(for: data.end)
        let trailing = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        let recent = data.days.filter { $0.start >= trailing && $0.start < today && $0.bucket.activeSeconds > 0 }
        let average = recent.isEmpty ? nil : recent.reduce(0) { $0 + settings.displayEnergy($1.bucket) } / Double(recent.count)
        let daysLeft = month.flatMap { calendar.dateComponents([.day], from: today, to: $0.end).day } ?? 0
        let fractionLeft = 1 - data.end.timeIntervalSince(today) / (calendar.dateInterval(of: .day, for: data.end)?.duration ?? 86400)
        let forecast = average.map { monthEnergy + $0 * (Double(max(0, daysLeft - 1)) + max(0, fractionLeft)) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(words("Monthly electricity", "月度电费")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Menu {
                    Button(words("Daily CSV…", "每日 CSV…")) { export(markdown: false) }
                    Button(words("Markdown report…", "Markdown 报告…")) { export(markdown: true) }
                } label: {
                    Label(words("Export", "导出"), systemImage: "square.and.arrow.up").font(.caption)
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            HStack(spacing: 12) {
                metric(words("Month to date", "本月累计"), money(monthEnergy, settings), tint: .primary)
                metric(words("Month-end projection", "预计月末"), forecast.map { money($0, settings) } ?? "—", tint: theme.green)
            }
            Text(words("Projection uses the monitored days of the past week.", "预测使用最近一周有采样的完整日期。"))
                .font(.system(size: 10)).foregroundStyle(.secondary)
            if let average {
                Text(words("Annualized ", "折合每年 ") + money(average * 365, settings) +
                     String(format: "  ·  %.2f kg CO₂", average * 365 / 1000 * 0.55))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .padding(11).dashboardCard(theme)
    }

    private func metric(_ name: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 21, weight: .semibold, design: .rounded))
                .monospacedDigit().foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func export(markdown: Bool) {
        let days = data.days.filter { $0.start >= calendar.startOfDay(for: data.start) && $0.start <= data.end }
        let basis = settings.basis == .soc ? "SoC telemetry" : "Wall estimate"
        let header = markdown
            ? "# WattsUp electricity ledger\n\nBasis: \(basis) · Currency: \(settings.currency)\n\n| Date | Energy (Wh) | Cost | Monitored hours |\n| --- | ---: | ---: | ---: |"
            : "date,basis,energy_wh,cost,currency,monitored_hours"
        let rows = days.map { item in
            let date = item.start.formatted(Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day().dateSeparator(.dash))
            let energy = settings.displayEnergy(item.bucket)
            let amount = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), energy / 1000 * settings.rate)
            let wh = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), energy)
            let hours = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), item.bucket.activeSeconds / 3600)
            return markdown ? "| \(date) | \(wh) | \(settings.currency)\(amount) | \(hours) |"
                : "\(date),\(basis),\(wh),\(amount),\(settings.currency),\(hours)"
        }
        let contents = ([header] + rows).joined(separator: "\n") + "\n"
        let panel = NSSavePanel()
        panel.allowedContentTypes = markdown ? [UTType(filenameExtension: "md") ?? .plainText] : [.commaSeparatedText]
        panel.nameFieldStringValue = markdown ? "wattsup-ledger.md" : "wattsup-ledger.csv"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try contents.write(to: url, atomically: true, encoding: .utf8) }
            catch {
                let alert = NSAlert(error: error)
                alert.runModal()
            }
        }
    }
}

private struct SpikeEventRow: View {
    let event: SpikeEvent
    let calendar: Calendar
    let words: Words
    let theme: DashboardTheme

    var body: some View {
        let domain = event.peakDomains.breakdown.keys.sorted().max {
            event.peakDomains.breakdown[$0, default: 0] < event.peakDomains.breakdown[$1, default: 0]
        } ?? "CPU"
        let seconds = Int(max(0, event.end.timeIntervalSince(event.start)))
        let style = Date.FormatStyle(locale: words.locale, calendar: calendar, timeZone: calendar.timeZone)
        HStack(alignment: .top, spacing: 9) {
            Circle().fill(theme.color(domain)).frame(width: 6, height: 6).padding(.top, 6)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.start.formatted(style.month(.abbreviated).day().hour().minute().second()))
                    .font(.system(size: 12, weight: .medium))
                Text(event.end.formatted(style.hour().minute().second()) +
                     String(format: "  ·  %d:%02d  ·  %.3f Wh", seconds / 60, seconds % 60, event.energyWh))
                    .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(formatPower(event.peakW)).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                Text(domainName(domain, words)).font(.system(size: 10)).foregroundStyle(theme.color(domain))
            }
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(theme.stroke).frame(height: 1) }
    }
}
