import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WattsUpCore

@MainActor
enum DemoScreenshots {
    static func export(to directory: URL, language: String = "en") throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try Date.ISO8601FormatStyle().parse("2026-10-22T21:20:00Z")
        let samples = points(until: now, calendar: calendar)
        let telemetry = TelemetryEngine.replay(samples, now: now,
                                               calendar: calendar, config: CollectorConfiguration(intervalSeconds: 15))
        let dashboard = DashboardState()
        dashboard.telemetry = telemetry
        let settings = SettingsState(demo: true)
        settings.language = language
        let live = LivePowerState()
        live.points = Array(samples.suffix(6))
        live.isFresh = true
        settings.report = StorageReport(samples: 38_600_000, logs: 1_490_000, cache: 284_000, metadata: 7_640,
            fileCount: 30, first: "2026-09-23", last: "2026-10-22", config: CollectorConfiguration(),
            installed: true, loaded: true, isSystem: true)

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, tab, open, scheme) in [
            ("overview", DashboardTab.overview, false, ColorScheme.dark),
            ("detail", DashboardTab.detail, false, ColorScheme.dark),
            ("ledger", DashboardTab.ledger, false, ColorScheme.dark),
            ("settings", DashboardTab.overview, true, ColorScheme.dark),
            ("overview-light", DashboardTab.overview, false, ColorScheme.light),
        ] {
            dashboard.select(tab)
            dashboard.settingsOpen = open
            settings.basis = tab == .ledger ? .wall : .soc
            let view = WattsUpRootView(dashboard: dashboard, live: live, settings: settings,
                                     previewSelection: tab == .detail ? now.addingTimeInterval(-7200) : nil)
                .environment(\.colorScheme, scheme)
                .environment(\.timeZone, calendar.timeZone)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            // AppKit hosting captures native controls and the real scroll viewport.
            let size = WattsUpRootView.popoverSize
            let bounds = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: bounds, styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let hosting = NSHostingView(rootView: view)
            hosting.frame = bounds
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            hosting.displayIfNeeded()
            guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                      pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                      bytesPerRow: 0, bitsPerPixel: 0)
            else { throw CocoaError(.fileWriteUnknown) }
            bitmap.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let output = NSMutableData()
            guard let image = bitmap.cgImage,
                  let png = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(png, image, nil)
            guard CGImageDestinationFinalize(png) else { throw CocoaError(.fileWriteUnknown) }
            try (output as Data).write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
        }
    }

    private static func points(until now: Date, calendar: Calendar) -> [SamplePoint] {
        let first = calendar.startOfDay(for: now).addingTimeInterval(-29 * 86400)
        return stride(from: 0, through: Int(now.timeIntervalSince(first)), by: 15).compactMap { offset in
            let timestamp = first.addingTimeInterval(Double(offset))
            let hour = Double(offset % 86400) / 3600
            let day = offset / 86400
            let weekday = (day + 2) % 7
            let activity = 1 + 0.17 * sin(Double(day) * 1.3)
            let wave = hour >= 8 && hour <= 17 ? pow(max(0, sin((hour - 8) * .pi / 9)), 1.7) : 0
            let rendering = hour >= 17 && hour <= 22 ? pow(max(0, sin((hour - 17) * .pi / 5)), 1.9) : 0
            let task = hour > 10 && hour < 20 ? pow(max(0, sin(Double(offset) / 590)), 42) * 10 : 0
            let burst = hour > 17 && hour < 22 ? pow(max(0, sin(Double(offset) / 780)), 40) * 12 : 0
            if day == 29 && hour >= 5.5 && hour < 6 { return nil }
            return SamplePoint(timestamp: timestamp, watts: DomainPower(
                cpu: 0.29 + activity * wave * (weekday < 5 ? 3.6 : 1.6) + 0.37 * rendering + task + burst * 0.18,
                gpu: 0.06 + activity * rendering * 3.3 + burst * 0.82,
                ane: 0.005 + wave * 0.16 + rendering * 0.18,
                dram: 0.04 + wave * 0.27 + rendering * 0.6
            ))
        }
    }
}
