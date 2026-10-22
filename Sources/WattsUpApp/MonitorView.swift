import SwiftUI
import Charts
import WattsUpCore

// MARK: - Main Monitor View

struct MonitorView: View {
    @EnvironmentObject var data: DataService
    @State private var showSettings = false
    @State private var selectedTab: AppTab = .overview

    enum AppTab: String, CaseIterable {
        case overview = "Overview"
        case detail = "Detail"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            // Capsule tab buttons — full area clickable
            capsuleTabBar
                .padding(.top, 8)
                .padding(.horizontal, 16)

            Group {
                switch selectedTab {
                case .overview: OverviewTab()
                case .detail:   DetailTab()
                }
            }
            .environmentObject(data)
            .frame(width: 420, height: 390)
        }
        .onAppear {
            NotificationCenter.default.addObserver(forName: .showSettings, object: nil, queue: .main) { _ in
                showSettings = true
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(data)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(data.isConnected ? .green : .red)
                .frame(width: 8, height: 8)

            Text(data.isConnected ? "Monitoring" : "Disconnected")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            if let sample = data.currentSample {
                Text(sample.timestamp, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            Button(action: { showSettings.toggle() }) {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Settings")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Capsule tab bar (full-area clickable)

    private var capsuleTabBar: some View {
        ZStack {
            // Outer capsule background
            Capsule()
                .fill(Color.secondary.opacity(0.12))

            HStack(spacing: 2) {
                ForEach(AppTab.allCases, id: \.self) { tab in
                    let isSelected = selectedTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            selectedTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.caption)
                            .fontWeight(isSelected ? .semibold : .regular)
                            .foregroundStyle(isSelected ? Color.primary : .secondary)
                            .frame(maxWidth: .infinity, minHeight: 28)
                    }
                    .buttonStyle(.plain)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.2) : .clear,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
            }
            .padding(2)
        }
    }
}

// MARK: - Settings View

struct SettingsView: View {
    @EnvironmentObject var data: DataService
    @Environment(\.dismiss) var dismiss
    @StateObject private var daemon = DaemonManager.shared
    @State private var retentionDays = 30
    @State private var showClearConfirm = false
    @State private var showUninstallConfirm = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.headline)
                Spacer()
                Button(action: { dismiss() }) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    // Display — multi-select time ranges
                    settingsSection(title: "Display", icon: "eye") {
                        VStack(spacing: 8) {
                            Text("Show in Overview")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            HStack(spacing: 6) {
                                ForEach(DataService.TimeRange.allCases, id: \.self) { range in
                                    let isOn = data.selectedRanges.contains(range)
                                    Button {
                                        toggleRange(range)
                                    } label: {
                                        Text(range.rawValue)
                                            .font(.caption)
                                            .fontWeight(isOn ? .semibold : .regular)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 5)
                                            .background(
                                                isOn
                                                    ? Color.accentColor.opacity(0.18)
                                                    : Color.secondary.opacity(0.08)
                                            )
                                            .foregroundStyle(isOn ? Color.primary : .secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Data Storage
                    settingsSection(title: "Data Storage", icon: "externaldrive") {
                        VStack(spacing: 10) {
                            HStack {
                                Text("Retention").font(.subheadline)
                                Spacer()
                                Stepper(value: $retentionDays, in: 1...365) {
                                    Text("\(retentionDays) days")
                                        .font(.subheadline.monospacedDigit())
                                }
                                .labelsHidden()
                                Text("\(retentionDays) days")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 60, alignment: .trailing)
                            }
                            .onChange(of: retentionDays) { _, newValue in
                                data.setRetention(days: newValue)
                            }

                            Button(role: .destructive) {
                                showClearConfirm = true
                            } label: {
                                Label("Clear All Data", systemImage: "trash")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    // Daemon
                    settingsSection(title: "Daemon", icon: "server.rack") {
                        VStack(spacing: 10) {
                            HStack {
                                Text("Status").font(.subheadline)
                                Spacer()
                                daemonStatusView
                            }

                            if daemon.isInstalled {
                                HStack(spacing: 8) {
                                    if daemon.isRunning {
                                        Button("Stop") {
                                            Task { try? await daemon.stopDaemon() }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    } else {
                                        Button("Start") {
                                            Task { try? await daemon.startDaemon() }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }

                                    Toggle("Auto-start", isOn: $daemon.autoStart)
                                        .toggleStyle(.switch)
                                        .scaleEffect(0.85)
                                        .onChange(of: daemon.autoStart) { _, newValue in
                                            Task {
                                                if newValue {
                                                    try? await daemon.installDaemon()
                                                } else {
                                                    try? await daemon.uninstallDaemon()
                                                }
                                            }
                                        }
                                }

                                Button(role: .destructive) {
                                    showUninstallConfirm = true
                                } label: {
                                    Label("Uninstall Daemon", systemImage: "minus.circle")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else {
                                Button {
                                    Task { try? await daemon.installDaemon() }
                                } label: {
                                    if daemon.isInstalling {
                                        HStack(spacing: 6) {
                                            ProgressView().scaleEffect(0.7)
                                            Text(daemon.installProgress).font(.caption)
                                        }
                                        .frame(maxWidth: .infinity)
                                    } else {
                                        Label("Install Daemon", systemImage: "plus.circle")
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(daemon.isInstalling)
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 380, height: 460)
        .onAppear {
            retentionDays = 30
            daemon.checkStatus()
        }
        .alert("Clear all historical data?", isPresented: $showClearConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { try? data.clearAllData() }
        }
        .alert("Uninstall daemon?", isPresented: $showUninstallConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Uninstall", role: .destructive) { Task { try? await daemon.uninstallDaemon() } }
        } message: {
            Text("This will stop the daemon and remove auto-start configuration. Historical data will be preserved.")
        }
    }

    private func toggleRange(_ range: DataService.TimeRange) {
        var newSet = data.selectedRanges
        if newSet.contains(range) {
            if newSet.count > 1 { newSet.remove(range) }
        } else {
            newSet.insert(range)
        }
        data.selectedRanges = newSet  // Assign new set to trigger @Published
    }

    private var daemonStatusView: some View {
        Group {
            if daemon.isRunning {
                Label("Running", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else if daemon.isInstalled {
                Label("Stopped", systemImage: "xmark.circle.fill").foregroundStyle(.red)
            } else {
                Label("Not Installed", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
        .font(.subheadline)
    }

    @ViewBuilder
    private func settingsSection<Content: View>(
        title: String, icon: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Overview Tab

struct OverviewTab: View {
    @EnvironmentObject var data: DataService

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                currentPowerCard

                // Show energy cards for each selected time range
                if data.selectedRanges.contains(.hour) {
                    energyCard(title: "Past 1 Hour", summary: data.summary1h)
                }
                if data.selectedRanges.contains(.day) {
                    energyCard(title: "Past 24 Hours", summary: data.summary24h)
                }
                if data.selectedRanges.contains(.week) {
                    energyCard(title: "Past 7 Days", summary: data.summary7d)
                }
                if data.selectedRanges.contains(.month) {
                    energyCard(title: "Past 30 Days", summary: data.summary30d)
                }
            }
            .padding(16)
        }
    }

    private var currentPowerCard: some View {
        VStack(spacing: 6) {
            Text("Current Power").font(.caption).foregroundStyle(.secondary)
            Text(String(format: "%.1f W", data.currentPowerW))
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.easeInOut(duration: 0.3), value: data.currentPowerW)
            if let sample = data.currentSample { componentBreakdown(sample) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
    }

    private func componentBreakdown(_ sample: PowerSample) -> some View {
        VStack(spacing: 4) {
            if !sample.cpuClusters.isEmpty {
                breakdownRow("CPU", sample.cpuClusters.values.reduce(0, +) / 1000, sample.totalSoCPowerW)
            }
            if let gpu = sample.gpuPowerMW { breakdownRow("GPU", gpu / 1000, sample.totalSoCPowerW) }
            if let ane = sample.anePowerMW, ane > 0 { breakdownRow("ANE", ane / 1000, sample.totalSoCPowerW) }
            if let dram = sample.dramPowerMW, dram > 0 { breakdownRow("DRAM", dram / 1000, sample.totalSoCPowerW) }
        }
        .padding(.horizontal, 24)
    }

    private func breakdownRow(_ label: String, _ valueW: Double, _ totalW: Double) -> some View {
        HStack {
            Text(label).font(.caption2).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 2)
                    .fill(.tint.opacity(0.5))
                    .frame(width: geo.size.width * (totalW > 0 ? valueW / totalW : 0))
            }
            .frame(height: 6)
            Text(String(format: "%.1fW", valueW))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 50, alignment: .trailing)
        }
    }

    private func energyCard(title: String, summary: EnergySummary?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary)

            if let summary {
                HStack(spacing: 20) {
                    stat("Avg", "\(DataService.formatW(summary.avgPowerW)) W")
                    stat("Peak", "\(DataService.formatW(summary.peakPowerW)) W")
                    stat("Energy", "\(DataService.formatWh(summary.energyWh)) Wh")
                }
                HStack {
                    stat("Min", "\(DataService.formatW(summary.minPowerW)) W")
                    Spacer()
                    stat("Wall ≈", "\(DataService.formatWh(summary.estimatedWallEnergyWh)) Wh")
                        .foregroundStyle(.secondary)
                }
                .font(.caption2)
            } else {
                HStack {
                    ProgressView().scaleEffect(0.7)
                    Text("Collecting data…")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.tertiary)
            Text(value).font(.caption.monospacedDigit())
        }
    }
}

// MARK: - Detail Tab

struct DetailTab: View {
    @EnvironmentObject var data: DataService

    var body: some View {
        // Read the series once per render. `data.chartPoints` arrives already
        // filtered and bucketed from the reader actor.
        let points = data.chartPoints
        let stats = ChartStats(of: points)

        return VStack(spacing: 12) {
            Picker("Range", selection: $data.chartRange) {
                ForEach(DataService.TimeRange.allCases, id: \.self) { range in
                    Text(range.rawValue).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 8)

            PowerChartView(points: points)
                .frame(height: 200)
                .padding(.horizontal, 8)

            if !points.isEmpty {
                statsFooter(stats)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            Spacer(minLength: 0)
        }
    }

    private func statsFooter(_ stats: ChartStats) -> some View {
        HStack(spacing: 16) {
            footerStat("Avg", "\(DataService.formatW(stats.avgW))W")
            footerStat("Min", "\(DataService.formatW(stats.minW))W")
            footerStat("Max", "\(DataService.formatW(stats.maxW))W")
            Spacer()
            footerStat("Points", "\(stats.count)")
        }
    }

    private func footerStat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 1) {
            Text(label).font(.system(size: 9)).foregroundStyle(.tertiary)
            Text(value).font(.caption2.monospacedDigit())
        }
    }
}
