import SwiftUI
import WattsUpCore

struct SettingsPaneView: View {
    @Bindable var settings: SettingsState
    let theme: DashboardTheme
    let words: Words
    let actions: DashboardActions
    @State private var confirmation: StorageAction?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            storageCard
            preferencesCard
            daemonCard
            if let notice = settings.notice {
                Label(notice, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
        }
        .disabled(settings.busy)
        .confirmationDialog(words("Confirm administrator action", "确认管理员操作"), isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        )) {
            if let confirmation {
                Button(confirmation == .logs ? words("Truncate logs", "截断日志") : words("Uninstall collector", "卸载采集器"), role: .destructive) {
                    actions.manage(confirmation, "")
                    self.confirmation = nil
                }
            }
        } message: {
            Text(confirmation == .logs ? words("Existing daemon log entries will be deleted.", "现有守护日志内容将被删除。")
                 : words("The collector will stop. Recorded history is preserved.", "采集器将停止，历史采样会保留。"))
        }
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(words("Data & cache", "数据与缓存")).font(.system(size: 13, weight: .semibold))
                Spacer()
                if let report = settings.report {
                    Text(bytes(report.total)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                }
                Button { Task { await actions.audit() } } label: {
                    Image(systemName: "arrow.clockwise").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel(words("Scan storage", "扫描存储"))
            }
            if let report = settings.report {
                let items: [(Int64, Color)] = [(report.samples, theme.accent), (report.logs, .orange),
                                               (report.cache, .cyan), (report.metadata, .gray)]
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(items.indices, id: \.self) { i in
                            Rectangle().fill(items[i].1)
                                .frame(width: report.total > 0 ? proxy.size.width * Double(items[i].0) / Double(report.total) : 0)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).background(theme.track)
                    .clipShape(Capsule())
                }.frame(height: 6)
                item(words("Raw samples", "原始采样"), report.samples, theme.accent,
                     "\(report.fileCount)" + words(" files", " 个文件") +
                     (report.first.map { "  ·  \($0) – \(report.last ?? $0)" } ?? ""))
                item(words("Collector logs", "守护日志"), report.logs, .orange,
                     report.logs > 5_000_000 ? words("Above rotation budget", "超过轮转预算") : nil)
                item(words("Rollup cache", "聚合缓存"), report.cache, .cyan)
                item(words("Summary & config", "摘要与配置"), report.metadata, .gray)
            } else {
                ProgressView(words("Scanning storage…", "正在扫描存储…")).controlSize(.small)
            }
            HStack {
                Button(words("Rebuild cache", "重建缓存")) { actions.manage(.rebuild, "") }
                Button(words("Reveal in Finder", "在 Finder 显示"), action: actions.reveal)
                Spacer(minLength: 0)
            }.controlSize(.small)
        }
        .padding(11).dashboardCard(theme)
    }

    private var preferencesCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(words("Measurement & display", "计量与显示")).font(.system(size: 13, weight: .semibold))
            HStack {
                Text(words("Electricity rate", "电价"))
                Spacer()
                Picker("", selection: $settings.currency) {
                    ForEach(["¥", "$", "€", "£"], id: \.self) { Text($0) }
                }.labelsHidden().fixedSize()
                TextField("", value: $settings.rate, format: .number.precision(.fractionLength(2...3)))
                    .frame(width: 60).accessibilityLabel(words("Price per kilowatt-hour", "每千瓦时价格"))
                    .onChange(of: settings.rate) { if !settings.rate.isFinite || settings.rate < 0 { settings.rate = 0 } }
                Text("/ kWh").foregroundStyle(.secondary)
            }
            HStack {
                Text(words("Platform baseline", "平台基础功耗"))
                Spacer()
                Slider(value: $settings.baseline, in: 0...30, step: 0.1).frame(width: 135)
                    .accessibilityLabel(words("Platform baseline", "平台基础功耗"))
                Text(String(format: "%.1f W", settings.baseline)).monospacedDigit().frame(width: 45, alignment: .trailing)
            }
            HStack {
                Text(words("Menu bar", "菜单栏"))
                Spacer()
                Picker("", selection: $settings.menu) {
                    Text(words("Watts", "瓦数")).tag(MenuAppearance.figure)
                    Text(words("Status dot", "状态色点")).tag(MenuAppearance.status)
                    Text(words("Sparkline", "微型柱图")).tag(MenuAppearance.sparkline)
                }.labelsHidden().fixedSize()
            }
            HStack {
                Text(words("Language", "语言"))
                Spacer()
                Picker("", selection: $settings.language) {
                    Text(words("System", "跟随系统")).tag("system")
                    Text("English").tag("en")
                    Text("简体中文").tag("zh")
                }.labelsHidden().fixedSize()
            }
        }.font(.system(size: 11)).controlSize(.small)
        .padding(11).dashboardCard(theme)
    }

    private var daemonCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(words("Collector", "守护采集器")).font(.system(size: 13, weight: .semibold))
                Spacer()
                if let report = settings.report {
                    Text(report.isSystem ? report.loaded ? words("Service loaded", "服务已加载")
                         : report.installed ? words("Stopped", "已停止") : words("Not installed", "未安装")
                         : words("Custom data folder", "自定义数据目录"))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let report = settings.report, report.isSystem {
                HStack {
                    Text(words("Retention", "保留天数"))
                    Spacer()
                    Menu {
                        ForEach([7, 14, 30, 90, 180, 365], id: \.self) { days in
                            Button("\(days)" + words(" days", " 天")) { actions.manage(.retention, "\(days)") }
                        }
                    } label: { Text("\(report.config.retentionDays)" + words(" days", " 天")) }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                HStack {
                    Text(words("Peak threshold (SoC)", "峰值阈值（SoC）"))
                    Spacer()
                    Menu {
                        ForEach([3, 5, 8, 12, 16, 24, 32, 48], id: \.self) { watts in
                            Button("\(watts) W") { actions.manage(.threshold, "\(watts)") }
                        }
                    } label: { Text(formatPower(report.config.spikeThresholdW)) }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                HStack {
                    Image(systemName: "lock.shield").foregroundStyle(.secondary)
                    Button(report.loaded ? words("Stop", "停止") : words("Start", "启动")) {
                        actions.manage(report.loaded ? .stop : .start, "")
                    }.disabled(!report.installed)
                    Button(report.installed ? words("Update", "更新") : words("Install", "安装")) {
                        actions.manage(.install, "")
                    }
                    Button(words("Truncate logs", "截断日志")) { confirmation = .logs }
                    if report.installed {
                        Button(words("Uninstall", "卸载")) { confirmation = .uninstall }
                    }
                }
                Text(words("Administrator access · logs rotate at 2 MiB", "需要管理员权限 · 日志达到 2 MiB 自动轮转"))
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11)).controlSize(.small)
        .padding(11).dashboardCard(theme)
    }

    private func item(_ title: String, _ amount: Int64, _ color: Color, _ detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 11))
                if let detail { Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit() }
            }
            Spacer()
            Text(bytes(amount)).font(.system(size: 11, weight: .medium)).monospacedDigit()
        }
    }

    private func bytes(_ amount: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: amount, countStyle: .file)
    }
}
