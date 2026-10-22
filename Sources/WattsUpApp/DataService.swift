import Foundation
import SwiftUI
import Combine
import WattsUpCore

/// Reads power data from the daemon's JSONL files and publishes it for the UI.
///
/// Owns no I/O: everything heavy lives in `SampleReader`, which runs on its own
/// actor. The main actor only receives a small, already-computed snapshot and
/// assigns it when it differs from what is on screen.
@MainActor
final class DataService: ObservableObject {

    // MARK: - Published state

    @Published var currentPowerW: Double = 0
    @Published var currentSample: PowerSample?
    @Published var summary1h: EnergySummary?
    @Published var summary24h: EnergySummary?
    @Published var summary7d: EnergySummary?
    @Published var summary30d: EnergySummary?
    @Published var isConnected: Bool = false

    /// Pre-bucketed chart series — ~30-170 points, never the raw buffer.
    @Published var chartPoints: [SamplePoint] = []
    @Published var retainedCount: Int = 0

    // Time range selection
    enum TimeRange: String, CaseIterable, Hashable {
        case hour = "1h"
        case day = "24h"
        case week = "7d"
        case month = "30d"

        var seconds: TimeInterval {
            switch self {
            case .hour: return 3600
            case .day: return 86400
            case .week: return 604800
            case .month: return 2_592_000
            }
        }
    }

    @Published var selectedRanges: Set<TimeRange> = [.hour] {
        didSet { if oldValue != selectedRanges { scheduleRefresh() } }
    }

    /// Range shown by the Detail chart. Set by the view; recomputes the series.
    @Published var chartRange: TimeRange = .hour {
        didSet { if oldValue != chartRange { scheduleRefresh() } }
    }

    // MARK: - Configuration

    let dataDir: URL
    private var store: PowerStore
    private var reader: SampleReader
    private var timer: Timer?

    /// Guards against overlapping refreshes when a tick outruns the last one.
    private var isRefreshing = false
    private var pendingRefresh = false

    init(dataDir: URL? = nil) {
        if let dir = dataDir {
            self.dataDir = dir
        } else {
            let defaultPath = "/Library/Application Support/WattsUp"
            let path = UserDefaults.standard.string(forKey: "wattsUpDataDir")
                ?? UserDefaults.standard.string(forKey: "powerMonitorDataDir")
                ?? defaultPath
            self.dataDir = URL(fileURLWithPath: path, isDirectory: true)
        }
        self.store = PowerStore(dataDir: self.dataDir)
        self.reader = SampleReader(store: self.store)
    }

    // MARK: - Lifecycle

    func start() {
        scheduleRefresh()
        timer = Timer.scheduledTimer(withTimeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scheduleRefresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    static let refreshInterval: TimeInterval = 2

    // MARK: - Refresh

    /// Kick off a refresh, coalescing requests that arrive while one is running.
    private func scheduleRefresh() {
        guard !isRefreshing else {
            pendingRefresh = true
            return
        }
        isRefreshing = true

        let reader = self.reader
        let ranges = selectedRanges
        let chartSeconds = chartRange.seconds

        Task { [weak self] in
            let snapshot = await reader.refresh(
                now: Date(), ranges: ranges, chartRangeSeconds: chartSeconds
            )
            await self?.apply(snapshot)
        }
    }

    private func apply(_ snapshot: ReaderSnapshot) {
        defer {
            isRefreshing = false
            if pendingRefresh {
                pendingRefresh = false
                scheduleRefresh()
            }
        }

        // Assign only on change. Publishing an unchanged value re-renders the
        // whole popover every tick, which is how a 2s poll feels like a stutter.
        if currentSample?.timestamp != snapshot.latestSample?.timestamp {
            currentSample = snapshot.latestSample
            currentPowerW = snapshot.latestSample?.totalSoCPowerW ?? 0
        }
        if summary1h != snapshot.summary1h { summary1h = snapshot.summary1h }
        if summary24h != snapshot.summary24h { summary24h = snapshot.summary24h }
        if summary7d != snapshot.summary7d { summary7d = snapshot.summary7d }
        if summary30d != snapshot.summary30d { summary30d = snapshot.summary30d }
        if chartPoints != snapshot.chartPoints { chartPoints = snapshot.chartPoints }
        if retainedCount != snapshot.retainedCount { retainedCount = snapshot.retainedCount }

        let connected = snapshot.latestSample != nil
        if isConnected != connected { isConnected = connected }
    }

    // MARK: - Mutations

    /// Clear all stored data.
    func clearAllData() throws {
        let samplesDir = dataDir.appendingPathComponent("samples", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(
            at: samplesDir, includingPropertiesForKeys: nil
        )
        for file in files where file.pathExtension == "jsonl" {
            try FileManager.default.removeItem(at: file)
        }
        currentSample = nil
        currentPowerW = 0
        summary1h = nil
        summary24h = nil
        summary7d = nil
        summary30d = nil
        chartPoints = []
        retainedCount = 0
        isConnected = false

        let reader = self.reader
        Task { await reader.invalidate() }
    }

    /// Update retention period.
    func setRetention(days: Int) {
        store = PowerStore(dataDir: dataDir, retentionDays: days)
        let newReader = SampleReader(store: store)
        reader = newReader
        Task { [weak self] in
            await newReader.invalidate()
            self?.scheduleRefresh()
        }
    }

    // MARK: - Formatting

    /// Format watt value for display.
    static func formatW(_ w: Double) -> String {
        String(format: w < 1 ? "%.2f" : "%.1f", w)
    }

    /// Format an energy value in watt-hours. The caller supplies the unit.
    static func formatWh(_ wh: Double) -> String {
        if wh < 0.01 { return String(format: "%.3f", wh) }
        if wh < 1 { return String(format: "%.2f", wh) }
        return String(format: "%.1f", wh)
    }
}
