import AppKit
import CryptoKit
import Foundation
import Observation
import OSLog
import WattsUpCore

enum DashboardTab: String, CaseIterable { case overview, detail, ledger }
enum PowerBasis: String, CaseIterable { case soc, wall }
enum BarMetric: String, CaseIterable { case power, energy, cost }
enum BarGrouping: String, CaseIterable { case hardware, time }
enum MenuAppearance: String, CaseIterable { case figure, status, sparkline }

@MainActor @Observable final class LivePowerState {
    var points: [SamplePoint] = []
    var isFresh = false
    var battery: BatteryTelemetry?
    var last: SamplePoint? { points.last }

    func update(_ points: [SamplePoint], interval: Int) {
        if self.points != points { self.points = points }
        let fresh = EnergyCalculator.fresh(last?.timestamp, interval: Double(interval))
        if isFresh != fresh { isFresh = fresh }
    }
}

@MainActor @Observable final class DashboardPageState {
    var range: PowerRange = .today
}

@MainActor @Observable final class DashboardState {
    private let pages = Dictionary(uniqueKeysWithValues: DashboardTab.allCases.map { ($0, DashboardPageState()) })

    var telemetry: TelemetrySnapshot?
    private(set) var tab: DashboardTab = .overview
    private(set) var mountedTabs: Set<DashboardTab> = [.overview]
    var grouping: BarGrouping = .hardware
    var metric: BarMetric = .power
    var detailDomain: String?
    var settingsOpen = false
    var isLoading = false
    var error: String?

    private static let signposter = OSSignposter(subsystem: "com.wattsup.app", category: "Performance")

    func page(_ tab: DashboardTab) -> DashboardPageState { pages[tab]! }

    func select(_ tab: DashboardTab) {
        let token = Self.signposter.beginInterval("Select dashboard tab")
        let range = page(self.tab).range
        let next = tab != .detail && range == .hour ? .today : range
        if page(tab).range != next { page(tab).range = next }
        if !mountedTabs.contains(tab) { mountedTabs.insert(tab) }
        self.tab = tab
        Self.signposter.endInterval("Select dashboard tab", token)
    }

    func select(_ range: PowerRange) {
        let token = Self.signposter.beginInterval("Select time range")
        if page(tab).range != range { page(tab).range = range }
        Self.signposter.endInterval("Select time range", token)
    }

}

@MainActor @Observable final class SettingsState {
    private let defaults: UserDefaults?
    var rate: Double { didSet { defaults?.set(rate, forKey: "kwhPrice") } }
    var currency: String { didSet { defaults?.set(currency, forKey: "currencySymbol") } }
    var baseline: Double { didSet { defaults?.set(baseline, forKey: "wallBaselineW") } }
    var language: String { didSet { defaults?.set(language, forKey: "dashboardLanguage") } }
    var basis: PowerBasis { didSet { defaults?.set(basis.rawValue, forKey: "powerBasis") } }
    var menu: MenuAppearance { didSet { defaults?.set(menu.rawValue, forKey: "menuAppearance") } }
    var report: StorageReport?
    var notice: String?
    var busy = false
    var wall: WallPowerModel { WallPowerModel(baselineW: baseline) }
    var words: Words { Words(chinese: language == "zh" || language == "system" && Locale.preferredLanguages.first?.hasPrefix("zh") == true) }

    init(demo: Bool = false) {
        let defaults: UserDefaults? = demo ? nil : .standard
        self.defaults = defaults
        func number(_ key: String) -> Double? { (defaults?.object(forKey: key) as? NSNumber)?.doubleValue }
        rate = number("kwhPrice") ?? number("electricityRate") ?? 0.6
        currency = defaults?.string(forKey: "currencySymbol") ?? "¥"
        baseline = number("wallBaselineW") ?? (demo ? 3.5 : WallPowerModel.platformBaseline())
        language = demo ? "en" : defaults?.string(forKey: "dashboardLanguage") ?? "system"
        basis = PowerBasis(rawValue: defaults?.string(forKey: "powerBasis") ?? "") ?? .soc
        menu = MenuAppearance(rawValue: defaults?.string(forKey: "menuAppearance") ?? "") ?? .status
    }

    func displayPower(_ value: Double) -> Double { basis == .wall ? wall.power(value) : value }
    func displayEnergy(_ bucket: PowerBucket) -> Double {
        basis == .wall ? wall.energy(bucket.energyWh, activeSeconds: bucket.activeSeconds) : bucket.energyWh
    }
}

struct Words {
    let chinese: Bool
    func callAsFunction(_ english: String, _ chinese: String) -> String { self.chinese ? chinese : english }
    var locale: Locale { Locale(identifier: chinese ? "zh-Hans" : "en") }

    func tab(_ tab: DashboardTab) -> String {
        switch tab {
        case .overview: self("Overview", "概览")
        case .detail: self("Detail", "明细")
        case .ledger: self("Ledger", "账本")
        }
    }

    func range(_ range: PowerRange) -> String {
        switch range {
        case .hour: self("1 hour", "1 小时")
        case .today: self("Today", "今天")
        case .week: self("7 days", "7 天")
        case .month: self("30 days", "30 天")
        case .all: self("All", "全部")
        }
    }
}

@MainActor final class DashboardController {
    let live = LivePowerState()
    let panelLive = LivePowerState()
    let dashboard = DashboardState()
    let settings = SettingsState()
    let store = PowerStore(dataDir: PowerStore.preferredDirectory)
    let storage = StorageService()
    let cacheURL: URL
    private let engine: TelemetryEngine
    private var historyTask: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    private var lastHistory = Date.distantPast
    private var liveInterval = 5
    var visible = false {
        didSet {
            if visible && !oldValue {
                panelLive.update(live.points, interval: liveInterval)
                refresh(force: true)
            }
        }
    }

    init() {
        let folder = URL.cachesDirectory.appendingPathComponent("com.wattsup.app", isDirectory: true)
        // Overrides remain independent from the default store and each other.
        let fingerprint = SHA256.hash(data: Data(store.dataDir.standardizedFileURL.path.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let namespace = store.dataDir == PowerStore.systemDirectory ? folder :
            folder.appendingPathComponent("stores/\(fingerprint)")
        cacheURL = namespace.appendingPathComponent("rollups_v2.json")
        engine = TelemetryEngine(store: store, cacheURL: cacheURL)
    }

    func start() {
        refresh(force: true)
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let store = self.store
                let readBattery = visible
                let current = await Task.detached(priority: .utility) {
                    (store.latestPoints(), store.configuration().intervalSeconds, readBattery ? BatteryTelemetry.read() : nil)
                }.value
                liveInterval = current.1
                live.update(current.0, interval: current.1)
                if visible {
                    panelLive.update(current.0, interval: current.1)
                    if panelLive.battery != current.2 { panelLive.battery = current.2 }
                    refresh()
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func refresh(force: Bool = false) {
        guard historyTask == nil, force || Date().timeIntervalSince(lastHistory) >= 15 else { return }
        lastHistory = Date()
        if dashboard.telemetry == nil { dashboard.isLoading = true }
        historyTask = Task(priority: .utility) {
            defer {
                historyTask = nil
                dashboard.isLoading = false
            }
            do {
                let prepared = try await engine.refresh(force: force) { [weak self] preview in
                    Task { @MainActor [weak self] in
                        guard let self, dashboard.telemetry == nil else { return }
                        dashboard.telemetry = preview
                    }
                }
                if dashboard.telemetry != prepared { dashboard.telemetry = prepared }
                dashboard.error = nil
            } catch {
                dashboard.error = error.localizedDescription
            }
        }
    }

    func auditStorage() async {
        do {
            settings.report = try await storage.scan(store: store, cache: cacheURL)
        } catch {
            settings.notice = error.localizedDescription
        }
    }

    func perform(_ action: StorageAction, value: String = "") {
        guard !settings.busy else { return }
        settings.busy = true
        settings.notice = nil
        Task {
            defer { settings.busy = false }
            do {
                if action == .rebuild {
                    await historyTask?.value
                    try await engine.clearCache()
                    dashboard.telemetry = nil
                    refresh(force: true)
                    await historyTask?.value
                    if let error = dashboard.error { settings.notice = error }
                } else {
                    guard store.dataDir == PowerStore.systemDirectory else { throw StorageError.customDirectory }
                    try await storage.admin(action, argument: value)
                    refresh(force: true)
                }
                await auditStorage()
            } catch {
                settings.notice = error.localizedDescription
            }
        }
    }
}
