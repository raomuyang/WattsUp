import AppKit
import SwiftUI
import WattsUpCore

struct DashboardTheme {
    var dark: Bool
    var background: Color { dark ? Color(red: 0.10, green: 0.11, blue: 0.14) : Color(white: 0.96) }
    var surface: Color { dark ? Color(red: 0.135, green: 0.146, blue: 0.178) : .white }
    var stroke: Color { (dark ? Color.white : Color.black).opacity(0.10) }
    var track: Color { (dark ? Color.white : Color.black).opacity(0.055) }
    var green: Color { dark ? Color(red: 0.37, green: 0.88, blue: 0.64) : Color(red: 0.06, green: 0.49, blue: 0.28) }
    var accent: Color { dark ? Color(red: 0.56, green: 0.65, blue: 1) : .indigo }

    func color(_ domain: String) -> Color {
        switch domain {
        case "CPU": accent
        case "GPU": dark ? Color(red: 0.34, green: 0.81, blue: 0.99) : .cyan
        case "ANE": green
        case "DRAM": dark ? Color(red: 0.98, green: 0.75, blue: 0.33) : .orange
        case "Platform": .purple
        default: .gray
        }
    }
}

extension View {
    func dashboardCard(_ theme: DashboardTheme) -> some View {
        background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(theme.stroke) }
    }
}

struct DashboardActions {
    var refresh: () -> Void = {}
    var expand: () -> Void = {}
    var quit: () -> Void = {}
    var audit: () async -> Void = {}
    var manage: (StorageAction, String) -> Void = { _, _ in }
    var reveal: () -> Void = {}
}

struct WattsUpRootView: View {
    static let popoverSize = CGSize(width: 448, height: 568)
    let dashboard: DashboardState
    let live: LivePowerState
    let settings: SettingsState
    var actions = DashboardActions()
    var standalone = false
    var previewSelection: Date?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = DashboardTheme(dark: colorScheme == .dark)
        let words = settings.words
        VStack(spacing: 0) {
            TopHeaderBar(live: live, settings: settings, dashboard: dashboard, theme: theme,
                         words: words, actions: actions, standalone: standalone)
            SegmentedNavBar(dashboard: dashboard, words: words, theme: theme)
            ZStack {
                ForEach(DashboardTab.allCases, id: \.self) { tab in
                    if dashboard.mountedTabs.contains(tab) {
                        let active = !dashboard.settingsOpen && dashboard.tab == tab
                        scrollPage {
                            DashboardContent(tab: tab, route: dashboard.page(tab), dashboard: dashboard, settings: settings, words: words,
                                             theme: theme, previewSelection: previewSelection)
                        }
                        .opacity(active ? 1 : 0)
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                    }
                }
                if dashboard.settingsOpen {
                    scrollPage {
                        SettingsPaneView(settings: settings, theme: theme, words: words, actions: actions)
                            .task { await actions.audit() }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            PopoverFooterBar(live: live, theme: theme, words: words, quit: actions.quit)
        }
        .frame(width: standalone ? nil : Self.popoverSize.width,
               height: standalone ? nil : Self.popoverSize.height)
        .foregroundStyle(.primary)
        .background(theme.background)
        .environment(\.locale, words.locale)
    }

    private func scrollPage<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(showsIndicators: false) {
            content().padding(.horizontal, 14).padding(.vertical, 7).frame(maxWidth: .infinity)
        }
    }
}

private struct DashboardContent: View {
    let tab: DashboardTab
    let route: DashboardPageState
    let dashboard: DashboardState
    let settings: SettingsState
    let words: Words
    let theme: DashboardTheme
    let previewSelection: Date?

    var body: some View {
        let range = route.range
        let calendar = dashboard.telemetry?.calendar ?? .current
        return VStack(spacing: 8) {
            RangeFilterBar(tab: tab, range: range, dashboard: dashboard, settings: settings, words: words, theme: theme)
            if let data = dashboard.telemetry?[range], data.stats.sampleCount > 0 {
                switch tab {
                case .overview:
                    KPIMetricStrip(data: data, settings: settings, words: words, theme: theme)
                    UnifiedPowerCard(data: data, range: range, calendar: calendar, dashboard: dashboard, settings: settings, words: words, theme: theme)
                case .detail:
                    DetailTrendView(data: data, range: range, calendar: calendar, dashboard: dashboard, settings: settings, words: words,
                                    theme: theme, previewSelection: previewSelection)
                case .ledger:
                    LedgerEventsView(data: data, calendar: calendar,
                                     settings: settings, words: words, theme: theme)
                }
            } else if let error = dashboard.error {
                Text(error).font(.caption).foregroundStyle(.secondary).padding(35)
            } else if dashboard.isLoading {
                ProgressView(words("Preparing power history…", "正在汇总用电历史…")).padding(35)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path").font(.title2).foregroundStyle(theme.accent)
                    Text(words("No samples in this range", "此时间范围暂无采样")).font(.headline)
                    Text(words("Check the collector in Settings or select another range.", "在设置中检查采集状态，或选择其他时间范围。"))
                        .font(.caption).foregroundStyle(.secondary)
                    Button(words("Open Settings", "打开设置")) { dashboard.settingsOpen = true }
                        .controlSize(.small).padding(.top, 2)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 54).dashboardCard(theme)
            }
        }
    }
}

private struct TopHeaderBar: View {
    let live: LivePowerState
    let settings: SettingsState
    let dashboard: DashboardState
    let theme: DashboardTheme
    let words: Words
    let actions: DashboardActions
    let standalone: Bool

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.dark ? .black : .white)
                .frame(width: 24, height: 24)
                .background(theme.accent, in: RoundedRectangle(cornerRadius: 7))
            Text("WattsUp").font(.system(size: 15, weight: .semibold))
            Spacer()
            if let battery = live.battery {
                let label = battery.onBattery ? words("On battery", "电池供电") : words("External power", "外接电源")
                let detail = battery.dischargeW.map { " · " + formatPower($0) } ?? ""
                Image(systemName: battery.onBattery ? "battery.50percent" : "powerplug")
                    .font(.caption).foregroundStyle(.secondary).help(label + detail).accessibilityLabel(label + detail)
            }
            if let latest = live.last, live.isFresh {
                let power = settings.displayPower(latest.totalW)
                HStack(spacing: 5) {
                    Circle().fill(theme.green).frame(width: 5, height: 5)
                    Text(String(format: "%.2f W", power)).monospacedDigit().fontWeight(.semibold)
                }
                .foregroundStyle(theme.green).font(.caption)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(theme.green.opacity(0.09), in: Capsule())
                .accessibilityLabel(words("Live power", "实时功率") + " " + String(format: "%.2f W", power))
            }
            icon("arrow.clockwise", words("Refresh", "刷新"), action: actions.refresh)
            if !standalone { icon("arrow.up.right.square", words("Open dashboard window", "打开独立窗口"), action: actions.expand) }
            icon(dashboard.settingsOpen ? "xmark" : "gearshape", words("Settings", "设置")) {
                dashboard.settingsOpen.toggle()
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
    }

    private func icon(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium))
                .frame(width: 20, height: 26)
        }
        .buttonStyle(.plain).foregroundStyle(.secondary).help(label).accessibilityLabel(label)
    }
}

private struct SegmentedNavBar: View {
    let dashboard: DashboardState
    let words: Words
    let theme: DashboardTheme

    var body: some View {
        Group {
            if dashboard.settingsOpen {
                HStack(spacing: 9) {
                    Button { dashboard.settingsOpen = false } label: {
                        Image(systemName: "chevron.left").frame(width: 24, height: 26)
                    }.buttonStyle(.plain).accessibilityLabel(words("Back to dashboard", "返回面板"))
                    Text(words("Settings", "设置")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                }
            } else {
                SegmentedControl(options: DashboardTab.allCases, selection: dashboard.tab, theme: theme,
                                 wide: true, label: words.tab, action: dashboard.select)
            }
        }
        .padding(.horizontal, 14).frame(height: 36)
    }
}

struct SegmentedControl<Option: Hashable>: View {
    let options: [Option]
    let selection: Option
    let theme: DashboardTheme
    var wide = false
    let label: (Option) -> String
    let action: (Option) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                Button { action(option) } label: {
                    Text(label(option)).font(.system(size: wide ? 12 : 11, weight: option == selection ? .semibold : .medium))
                        .lineLimit(1)
                        .padding(.horizontal, wide ? 4 : 8)
                        .frame(maxWidth: wide ? .infinity : nil)
                        .frame(height: wide ? 26 : 22)
                        .foregroundStyle(option == selection ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .background(option == selection ? theme.surface : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .overlay {
                            if option == selection { RoundedRectangle(cornerRadius: 6).strokeBorder(theme.stroke) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(option == selection ? .isSelected : [])
            }
        }
        .padding(2)
        .background(theme.track, in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct RangeFilterBar: View {
    let tab: DashboardTab
    let range: PowerRange
    let dashboard: DashboardState
    let settings: SettingsState
    let words: Words
    let theme: DashboardTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                SegmentedControl(options: tab == .detail ? PowerRange.allCases : [.today, .week, .month, .all],
                                 selection: range, theme: theme, label: words.range, action: dashboard.select)
                Spacer(minLength: 0)
                Menu {
                    Button(words("SoC telemetry", "SoC 芯片遥测")) { settings.basis = .soc }
                    Button(words("Wall estimate", "整机插座估算")) { settings.basis = .wall }
                } label: {
                    Text(settings.basis == .soc ? words("SoC telemetry", "SoC 芯片遥测") : words("Wall estimate", "整机插座估算"))
                        .font(.caption).lineLimit(1)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .padding(.horizontal, 7).frame(height: 26)
                .background(theme.track, in: RoundedRectangle(cornerRadius: 7))
            }
            Text(settings.basis == .soc
                 ? words("Apple Silicon power domains · gaps excluded from energy", "Apple Silicon 芯片分项功耗 · 采样断档不计电量")
                 : words("Estimated wall draw · platform baseline and PSU losses included", "整机插座估算 · 含平台基础功耗和电源损耗"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
}

private struct PopoverFooterBar: View {
    let live: LivePowerState
    let theme: DashboardTheme
    let words: Words
    let quit: () -> Void
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(live.isFresh ? theme.green : .orange).frame(width: 6, height: 6)
            Text(live.isFresh ? words("Collecting telemetry", "正在采集") : words("Waiting for fresh samples", "等待新采样"))
            if let last = live.last {
                Text("·").foregroundStyle(.tertiary)
                Text(last.timestamp, format: Date.FormatStyle(locale: words.locale, timeZone: timeZone).hour().minute().second()).monospacedDigit()
            }
            Spacer()
            Button(words("Quit", "退出"), action: quit).buttonStyle(.plain)
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .padding(.horizontal, 14).frame(height: 36)
        .overlay(alignment: .top) { Rectangle().fill(theme.stroke).frame(height: 1) }
    }
}
