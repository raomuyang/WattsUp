import Foundation
import Testing
@testable import WattsUpCore

struct TelemetryTests {
    private let date = Date(timeIntervalSince1970: 1_800_057_600)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func scratch() throws -> URL {
        let directory = URL.currentDirectory().appendingPathComponent(".build/test-fixtures/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func sample(_ date: Date, watts: Double) -> PowerSample {
        PowerSample(timestamp: date, cpuClusters: [:], packagePowerMW: watts * 1000)
    }

    private func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    @Test func testRollupMatchesRawExtremaAndSplitsMidnight() async throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PowerStore(dataDir: directory)
        let midnight = calendar.startOfDay(for: date)
        let keyBefore = store.dayKey(for: midnight.addingTimeInterval(-5), calendar: calendar)
        let keyAfter = store.dayKey(for: midnight, calendar: calendar)
        try FileManager.default.createDirectory(at: store.samplesDir, withIntermediateDirectories: true)
        let previous = store.samplesDir.appendingPathComponent(keyBefore + ".jsonl")
        let current = store.samplesDir.appendingPathComponent(keyAfter + ".jsonl")
        func write(_ values: [(Double, Double)], to url: URL) throws {
            var data = Data()
            let encoder = PowerSample.jsonEncoder
            for (seconds, value) in values {
                data.append(try encoder.encode(sample(midnight.addingTimeInterval(seconds), watts: value)))
                data.append(10)
            }
            try data.write(to: url)
        }
        try write([(-8, 4), (-3, 10)], to: previous)
        try write([(2, 20), (7, 2), (9000, 1)], to: current)
        let engine = TelemetryEngine(store: store, cacheURL: directory.appendingPathComponent("rollups_v2.json"))
        let all = try await engine.refresh(now: midnight.addingTimeInterval(9200), calendar: calendar)
        let today = try #require(all[.today])
        #expect(today.stats.minW == 1)
        #expect(today.stats.maxW == 20)
        #expect(abs(today.stats.energyWh - ((18 * 2 + 11 * 5) / 3600.0)) < 1e-10)
        #expect(today.stats.activeSeconds == 7)
        #expect(today.stats.gapCount == 1)
        #expect(today.events.first?.peakW == 20)
        #expect(today.events.first?.start == midnight.addingTimeInterval(-3))
        #expect(today.events.first?.end == midnight.addingTimeInterval(2))
        #expect(all[.all]?.stats.activeSeconds == 15)
        #expect(abs(today.timeBands.reduce(0) { $0 + $1.energyWh } - (today.stats.energyWh)) < 1e-10)
        #expect(today.heatmap.count == 168)
    }

    @Test func testCacheRelaunchPartialAppendReplacementAndRemoval() async throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PowerStore(dataDir: directory)
        let start = date
        let now = start.addingTimeInterval(20)
        let cache = directory.appendingPathComponent("rollups_v2.json")
        let engine = TelemetryEngine(store: store, cacheURL: cache)
        try store.append(sample(start, watts: 1))
        try store.append(sample(start.addingTimeInterval(5), watts: 20))
        let initial = try await engine.refresh(now: now, calendar: calendar)
        #expect(initial[.all]?.stats.sampleCount == 2)
        #expect(FileManager.default.fileExists(atPath: cache.path))

        let url = try #require(store.sampleFiles().first)
        var line = try PowerSample.jsonEncoder.encode(sample(start.addingTimeInterval(10), watts: 2))
        try append(Data(line.prefix(10)), to: url)
        let relaunched = TelemetryEngine(store: store, cacheURL: cache)
        let partial = try await relaunched.refresh(now: now, calendar: calendar)
        #expect(partial[.all]?.stats.sampleCount == 2)
        line.append(10)
        try append(Data(line.dropFirst(10)), to: url)
        let appended = try await relaunched.refresh(now: now, calendar: calendar, force: true)
        #expect(appended[.all]?.stats.sampleCount == 3)
        #expect(appended[.all]?.stats.maxW == 20)
        #expect(appended[.all]?.trend.first?.bucket.maxW == 20)

        try line.write(to: url, options: .atomic)
        let replaced = try await relaunched.refresh(now: now, calendar: calendar, force: true)
        #expect(replaced[.all]?.stats.sampleCount == 1)
        #expect(replaced[.all]?.stats.maxW == 2)
        try FileManager.default.removeItem(at: url)
        let removed = try await relaunched.refresh(now: now, calendar: calendar, force: true)
        #expect(removed[.all]?.stats.sampleCount == 0)
    }

    @Test func testRetentionUsesFilenameAndRangeAllowsDifferentTimeZone() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PowerStore(dataDir: directory)
        let current = calendar.startOfDay(for: date).addingTimeInterval(60)
        try store.append(sample(current, watts: 5))
        let last = try #require(store.sampleFiles().first)
        let alternate = last.deletingLastPathComponent().appendingPathComponent(
            store.dayKey(for: current.addingTimeInterval(-86400), calendar: calendar) + ".jsonl")
        if last != alternate { try FileManager.default.moveItem(at: last, to: alternate) }
        let old = last.deletingLastPathComponent().appendingPathComponent("2000-01-01.jsonl")
        try Data().write(to: old)
        #expect(store.readPoints(from: current, to: current).map(\.totalW) == [5])
        try store.removeExpiredFiles(retentionDays: 7, now: current)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(FileManager.default.fileExists(atPath: alternate.path))
    }

    @Test func testCollectorConfigurationAndWidgetSummaryRoundTrip() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PowerStore(dataDir: directory)
        let config = directory.appendingPathComponent("config.json")
        try Data(#"{"retentionDays":90,"spikeThresholdW":12}"#.utf8).write(to: config)
        #expect(store.configuration() == CollectorConfiguration(retentionDays: 90, spikeThresholdW: 12))
        let samples = [SamplePoint(timestamp: date, watts: DomainPower(cpu: 0.5)),
                       SamplePoint(timestamp: date.addingTimeInterval(5), watts: DomainPower(cpu: 1))]
        let stats = EnergyCalculator.aggregate(samples[...])
        try store.writeSummary(CollectorSummary(generated: date, intervalSeconds: 5, sparkline: samples,
                                                lastHour: stats, lastDay: stats))
        let summary = try #require(store.readSummary())
        #expect(summary.sparkline == samples)
        #expect(summary.lastHour == stats)
        #expect(summary.lastDay == stats)
    }

    @Test func testLastHourAgreesWithRawWidgetIntegration() throws {
        let now = calendar.startOfDay(for: date).addingTimeInterval(7207)
        let start = EnergyCalculator.lastHourStart(at: now)
        let samples = [-4.0, 1, 6, 307, 312].map { offset in
            SamplePoint(timestamp: start.addingTimeInterval(offset),
                        watts: DomainPower(cpu: offset < 0 ? 2 : 8, gpu: 0.5))
        }
        let replay = TelemetryEngine.replay(samples, now: now, calendar: calendar)
        let chart = try #require(replay[.hour]?.stats)
        let widget = EnergyCalculator.aggregate(samples[...], from: start, through: now)
        #expect(abs(chart.energyWh - widget.energyWh) < 1e-10)
        #expect(chart.activeSeconds == widget.activeSeconds)
        #expect(chart.minW == widget.minW)
        #expect(chart.maxW == widget.maxW)
        #expect(chart.gapCount == widget.gapCount)
        #expect(replay[.hour]?.trend.last?.segment == 1)
    }

    @Test func testProfileInstalledHistoryWhenRequested() async throws {
        guard let path = ProcessInfo.processInfo.environment["WATTSUP_PROFILE_DATA"], !path.isEmpty else {
            return
        }
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PowerStore(dataDir: URL(fileURLWithPath: path, isDirectory: true))
        let cache = directory.appendingPathComponent("rollups_v2.json")
        let time = ContinuousClock()
        let engine = TelemetryEngine(store: store, cacheURL: cache)
        let now = Date()
        let start = time.now
        let cold = try await engine.refresh(now: now)
        let coldDuration = start.duration(to: time.now)
        let warmStart = time.now
        let warm = try await TelemetryEngine(store: store, cacheURL: cache).refresh()
        let warmDuration = warmStart.duration(to: time.now)
        let deltaStart = time.now
        _ = try await engine.refresh(now: now.addingTimeInterval(1))
        let deltaDuration = deltaStart.duration(to: time.now)
        #expect((cold[.all]?.stats.sampleCount ?? 0) > 0)
        // A live collector may append while this benchmark is reading. The
        // separate cache fixture test asserts exact counts with a fixed store.
        let coldCount = cold[.all]?.stats.sampleCount ?? 0
        let warmCount = warm[.all]?.stats.sampleCount ?? 0
        #expect(abs(coldCount - warmCount) < 20)
        let selectionStart = time.now
        var count = 0
        for index in 0..<100_000 {
            let range: PowerRange = index.isMultiple(of: 2) ? .today : .month
            count += warm[range]?.trend.count ?? 0
        }
        let selection = selectionStart.duration(to: time.now)
        #expect((count) > 0)
        print("Profile: \(cold[.all]?.stats.sampleCount ?? 0) samples; cold \(coldDuration); warm \(warmDuration); incremental check \(deltaDuration); 100k lookups \(selection)")
    }
}
