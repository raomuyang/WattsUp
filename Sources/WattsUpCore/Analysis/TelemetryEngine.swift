import Foundation

public enum PowerRange: String, CaseIterable, Sendable {
    case hour, today, week, month, all
}

public struct TimedBucket: Identifiable, Equatable, Sendable {
    public let start: Date
    public let bucket: PowerBucket
    public var segment = 0
    public var id: Date { start }
}

public struct SpikeEvent: Codable, Equatable, Identifiable, Sendable {
    public let start: Date
    public var end: Date
    public var peakW: Double
    public var peakDomains: DomainPower
    public var energyWh: Double
    public var id: Date { start }

    mutating func add(_ point: SamplePoint, after previous: SamplePoint) {
        end = point.timestamp
        energyWh += (previous.totalW + point.totalW) * end.timeIntervalSince(previous.timestamp) / 7200
        if point.totalW > peakW {
            peakW = point.totalW
            peakDomains = point.watts
        }
    }
}

public struct DashboardSnapshot: Equatable, Sendable {
    public let start: Date
    public let end: Date
    public let stats: PowerBucket
    public let bars: [TimedBucket]
    public let trend: [TimedBucket]
    public let heatmap: [PowerBucket]
    public let timeBands: [PowerBucket]
    public let events: [SpikeEvent]
    public let days: [TimedBucket]
}

public struct TelemetrySnapshot: Equatable, Sendable {
    public let ranges: [PowerRange: DashboardSnapshot]
    public let calendar: Calendar

    public subscript(range: PowerRange) -> DashboardSnapshot? { ranges[range] }
}

private struct RollupFile: Codable {
    var inode: UInt64
    var size: UInt64 = 0
    var modified = Date.distantPast
    var offset: UInt64 = 0
    var first: SamplePoint?
    var last: SamplePoint?
    var minutes: [Date: PowerBucket] = [:]
    var hours: [Date: PowerBucket] = [:]
    var events: [SpikeEvent] = []
    var openEvent: SpikeEvent?

    mutating func ingest(_ point: SamplePoint, config: CollectorConfiguration, minuteStart: Date, calendar: Calendar) {
        let previous = last
        if let previous, point.timestamp <= previous.timestamp { return }
        if first == nil { first = point }
        last = point

        let hour = calendar.dateInterval(of: .hour, for: point.timestamp)?.start ?? point.timestamp
        let minute = point.timestamp.floor(seconds: 60)
        hours[hour, default: PowerBucket()].observe(point)
        if minute >= minuteStart { minutes[minute, default: PowerBucket()].observe(point) }
        if let previous {
            integrate(from: previous, to: point, config: config, minuteStart: minuteStart, calendar: calendar)
        }
        let high = point.totalW >= config.spikeThresholdW
        if high, var active = openEvent, let previous,
           point.timestamp.timeIntervalSince(previous.timestamp) <= EnergyCalculator.gapThreshold(interval: Double(config.intervalSeconds)) {
            active.add(point, after: previous)
            openEvent = active
        } else {
            if let active = openEvent {
                events.append(active)
                // Retain the leading event for midnight stitching and the latest 100 for the ledger.
                if events.count > 201 { events.removeSubrange(1...100) }
            }
            openEvent = high ? SpikeEvent(start: point.timestamp, end: point.timestamp,
                                           peakW: point.totalW, peakDomains: point.watts, energyWh: 0) : nil
        }
    }

    mutating func integrate(from previous: SamplePoint, to point: SamplePoint, config: CollectorConfiguration,
                            minuteStart: Date, calendar: Calendar) {
        let span = point.timestamp.timeIntervalSince(previous.timestamp)
        guard span > 0 else { return }
        if span > EnergyCalculator.gapThreshold(interval: Double(config.intervalSeconds)) {
            let hour = calendar.dateInterval(of: .hour, for: point.timestamp)?.start ?? point.timestamp
            let minute = point.timestamp.floor(seconds: 60)
            hours[hour, default: PowerBucket()].gapCount += 1
            if minute >= minuteStart { minutes[minute, default: PowerBucket()].gapCount += 1 }
            return
        }
        // Split at the bucket boundary using linear interpolation. Midnight
        // intervals contribute only their actual share to each calendar day.
        var start = previous.timestamp
        while start < point.timestamp {
            let hour = calendar.dateInterval(of: .hour, for: start)
            let minute = start.floor(seconds: 60)
            let end = min(point.timestamp, minute.addingTimeInterval(60), hour?.end ?? point.timestamp)
            let seconds = end.timeIntervalSince(start)
            let weight = (start.timeIntervalSince(previous.timestamp) + end.timeIntervalSince(previous.timestamp)) / (2 * span)
            let energy = (previous.watts * (1 - weight) + point.watts * weight) * (seconds / 3600)
            hours[hour?.start ?? start, default: PowerBucket()].integrate(energy, seconds: seconds)
            if minute >= minuteStart { minutes[minute, default: PowerBucket()].integrate(energy, seconds: seconds) }
            start = end
        }
    }
}

private struct RollupCache: Codable {
    var version = 2
    var calendar: Calendar
    var config: CollectorConfiguration
    var files: [String: RollupFile] = [:]
}

private extension Date {
    func floor(seconds: Double) -> Date {
        Date(timeIntervalSince1970: (timeIntervalSince1970 / seconds).rounded(.down) * seconds)
    }
}

/// Owns disk I/O and prepared snapshots. UI selection only reads a dictionary.
public actor TelemetryEngine {
    private let store: PowerStore
    private let cacheURL: URL
    private var cache: RollupCache?
    private var snapshot: TelemetrySnapshot?
    private var publishedAt: Date?
    private var lastPersisted: Date?
    private var needsPersist = false

    public init(store: PowerStore, cacheURL: URL) {
        self.store = store
        self.cacheURL = cacheURL
    }

    public func clearCache() throws {
        if FileManager.default.fileExists(atPath: cacheURL.path) {
            try FileManager.default.removeItem(at: cacheURL)
        }
        cache = nil
        snapshot = nil
        publishedAt = nil
    }

    public func refresh(now: Date = Date(), calendar: Calendar = .current, force: Bool = false,
                        preview: (@Sendable (TelemetrySnapshot) -> Void)? = nil) throws -> TelemetrySnapshot {
        let config = store.configuration()
        var working = cache ?? load(calendar: calendar, config: config)
        // A new integration threshold or changed local time zone invalidates the old buckets.
        if working.calendar != calendar || working.config.intervalSeconds != config.intervalSeconds
            || working.config.spikeThresholdW != config.spikeThresholdW {
            working = RollupCache(calendar: calendar, config: config)
            snapshot = nil
        }
        let today = calendar.startOfDay(for: now)
        let minuteStart = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let files = try store.sampleFiles()
        let publishPreview = working.files.isEmpty ? preview : nil
        var previewPublished = false
        let names = Set(files.map(\.lastPathComponent))
        var changed = false
        for name in Array(working.files.keys) where !names.contains(name) {
            working.files.removeValue(forKey: name)
            changed = true
        }

        for file in files.reversed() {
            // The POSIX identity distinguishes a replacement from an append.
            let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
            guard let inode = (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value,
                  let size = (attrs?[.size] as? NSNumber)?.uint64Value,
                  let modified = attrs?[.modificationDate] as? Date else { continue }
            let name = file.lastPathComponent
            if let existing = working.files[name], existing.inode == inode,
               existing.size == size, existing.modified == modified { continue }
            var rollup = working.files.removeValue(forKey: name) ?? RollupFile(inode: inode)
            if rollup.inode != inode || size < rollup.size || (size == rollup.size && modified != rollup.modified) {
                rollup = RollupFile(inode: inode)
            }
            do {
                rollup.offset = try store.scan(file, from: rollup.offset, limit: size) { point in
                    rollup.ingest(point, config: config, minuteStart: minuteStart, calendar: calendar)
                }
                rollup.size = size
                rollup.modified = modified
                changed = true
            } catch {
                // A concurrent cleanup may remove this file between stat and open.
                if !FileManager.default.fileExists(atPath: file.path) { continue }
                throw error
            }
            working.files[name] = rollup
            if let publishPreview, !previewPublished, let last = rollup.last, last.timestamp >= today {
                let recent = Self.prepare(working, now: now)
                publishPreview(TelemetrySnapshot(ranges: recent.ranges.filter { $0.key == .today || $0.key == .hour },
                                                 calendar: calendar))
                previewPublished = true
            }
        }

        // Prune fine-grained data once per calendar day, so old cache entries stay compact.
        if cache == nil || publishedAt.map({ !calendar.isDate($0, inSameDayAs: now) }) == true {
            for name in Array(working.files.keys) {
                let retained = working.files[name]?.minutes.filter { $0.key >= minuteStart } ?? [:]
                working.files[name]?.minutes = retained
            }
        }
        cache = working
        needsPersist = needsPersist || changed
        if needsPersist && (force || now.timeIntervalSince(lastPersisted ?? .distantPast) >= 60) {
            // Read-only/custom cache directories still support in-memory operation.
            do {
                try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(working).write(to: cacheURL, options: .atomic)
                lastPersisted = now
                needsPersist = false
            } catch {
                lastPersisted = now
            }
        }
        if !changed, !force, let snapshot, let publishedAt, now.timeIntervalSince(publishedAt) < 60 {
            return snapshot
        }
        let prepared = Self.prepare(working, now: now)
        snapshot = prepared
        publishedAt = now
        return prepared
    }

    private func load(calendar: Calendar, config: CollectorConfiguration) -> RollupCache {
        if let data = try? Data(contentsOf: cacheURL), let decoded = try? JSONDecoder().decode(RollupCache.self, from: data),
           decoded.version == 2 { return decoded }
        return RollupCache(calendar: calendar, config: config)
    }

    public static func replay(_ points: [SamplePoint], now: Date, calendar: Calendar,
                              config: CollectorConfiguration = CollectorConfiguration()) -> TelemetrySnapshot {
        var rollup = RollupFile(inode: 0)
        let today = calendar.startOfDay(for: now)
        let minuteStart = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        for point in points {
            rollup.ingest(point, config: config, minuteStart: minuteStart, calendar: calendar)
        }
        return prepare(RollupCache(calendar: calendar, config: config, files: ["replay": rollup]), now: now)
    }

    private static func prepare(_ cache: RollupCache, now: Date) -> TelemetrySnapshot {
        let calendar = cache.calendar
        let today = calendar.startOfDay(for: now)
        let hourStart = EnergyCalculator.lastHourStart(at: now)
        let recentStart = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        var minute: [Date: PowerBucket] = [:]
        var hour: [Date: PowerBucket] = [:]
        var events: [SpikeEvent] = []
        var previous: RollupFile?
        var boundary = RollupFile(inode: 0)
        let files = cache.files.values.sorted { ($0.first?.timestamp ?? .distantFuture) < ($1.first?.timestamp ?? .distantFuture) }
        for file in files {
            for (date, item) in file.minutes where date >= recentStart { minute[date, default: PowerBucket()].merge(item) }
            for (date, item) in file.hours { hour[date, default: PowerBucket()].merge(item) }
            let firstEvent = file.events.first ?? file.openEvent
            var joined = false
            if let last = previous?.last, let first = file.first, first.timestamp > last.timestamp {
                boundary.integrate(from: last, to: first, config: cache.config, minuteStart: recentStart, calendar: calendar)
                if let active = previous?.openEvent, events.last?.end == active.end, let firstEvent,
                   firstEvent.start == first.timestamp,
                   first.timestamp.timeIntervalSince(last.timestamp) <= EnergyCalculator.gapThreshold(interval: Double(cache.config.intervalSeconds)),
                   var merged = events.popLast() {
                    merged.add(first, after: last)
                    merged.end = firstEvent.end
                    merged.energyWh += firstEvent.energyWh
                    if firstEvent.peakW > merged.peakW {
                        merged.peakW = firstEvent.peakW
                        merged.peakDomains = firstEvent.peakDomains
                    }
                    events.append(merged)
                    joined = true
                }
            }
            events.append(contentsOf: joined ? Array(file.events.dropFirst()) : file.events)
            if let open = file.openEvent, !joined || !file.events.isEmpty { events.append(open) }
            if file.last != nil { previous = file }
        }
        for (date, item) in boundary.minutes { minute[date, default: PowerBucket()].merge(item) }
        for (date, item) in boundary.hours { hour[date, default: PowerBucket()].merge(item) }

        var days: [Date: PowerBucket] = [:]
        var heat = Array(repeating: PowerBucket(), count: 168)
        let heatStart = calendar.date(byAdding: .day, value: -27, to: today) ?? today
        for (date, item) in hour {
            days[calendar.startOfDay(for: date), default: PowerBucket()].merge(item)
            if date >= heatStart {
                let values = calendar.dateComponents([.weekday, .hour], from: date)
                if let weekday = values.weekday, let h = values.hour {
                    heat[((weekday + 5) % 7) * 24 + h].merge(item)
                }
            }
        }

        func timed(_ source: [Date: PowerBucket], since start: Date, limit: Int, width: Double? = nil) -> [TimedBucket] {
            var items = source.filter { $0.key >= start && $0.key <= now }
            if let width {
                var grouped: [Date: PowerBucket] = [:]
                for (date, bucket) in items {
                    let key = start.addingTimeInterval((date.timeIntervalSince(start) / width).rounded(.down) * width)
                    grouped[key, default: PowerBucket()].merge(bucket)
                }
                items = grouped
            }
            var sorted = items.keys.sorted().map { TimedBucket(start: $0, bucket: items[$0]!) }
            if sorted.count > limit {
                let stride = Int(ceil(Double(sorted.count) / Double(limit)))
                sorted = Swift.stride(from: 0, to: sorted.count, by: stride).map { index in
                    var result = PowerBucket()
                    for item in sorted[index..<min(sorted.count, index + stride)] { result.merge(item.bucket) }
                    return TimedBucket(start: sorted[index].start, bucket: result)
                }
            }
            return sorted
        }

        let allDays = timed(days, since: .distantPast, limit: .max)
        var ranges: [PowerRange: DashboardSnapshot] = [:]
        for range in PowerRange.allCases {
            let start: Date
            switch range {
            case .hour: start = hourStart
            case .today: start = today
            case .week: start = calendar.date(byAdding: .day, value: -6, to: today) ?? today
            case .month: start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
            case .all: start = allDays.first?.start ?? today
            }
            let bars: [TimedBucket]
            let trend: [TimedBucket]
            let exact: [TimedBucket]
            switch range {
            case .hour:
                exact = timed(minute, since: start, limit: 120)
                bars = timed(minute, since: start, limit: 30, width: 120)
                trend = exact
            case .today:
                exact = timed(hour, since: start, limit: 30)
                bars = exact
                trend = timed(minute, since: start, limit: 120, width: 900)
            case .week:
                exact = timed(days, since: start, limit: 7)
                bars = timed(hour, since: start, limit: 30, width: 21600)
                trend = timed(hour, since: start, limit: 120, width: 7200)
            case .month, .all:
                exact = allDays.filter { $0.start >= start }
                bars = timed(days, since: start, limit: 30)
                trend = timed(days, since: start, limit: 120)
            }
            var stats = PowerBucket()
            for item in exact { stats.merge(item.bucket) }
            var bands = Array(repeating: PowerBucket(), count: 4)
            for (date, item) in (range == .hour ? minute : hour) where date >= start && date <= now {
                let band = calendar.component(.hour, from: date) / 6
                bands[band].merge(item)
            }
            let expected: Double
            switch range {
            case .hour: expected = 60
            case .today: expected = 900
            case .week: expected = 7200
            case .month: expected = 90_000 // A fall-back day may last 25 hours.
            case .all: expected = 90_000 * ceil(Double(max(1, exact.count)) / 120)
            }
            var last: Date?
            var segment = 0
            let continuousTrend = trend.compactMap { item -> TimedBucket? in
                guard item.bucket.activeSeconds > 0 else { return nil }
                if let last, item.start.timeIntervalSince(last) > expected * 1.1 { segment += 1 }
                last = item.start
                return TimedBucket(start: item.start, bucket: item.bucket, segment: segment)
            }
            ranges[range] = DashboardSnapshot(start: start, end: now, stats: stats, bars: bars, trend: continuousTrend,
                heatmap: heat, timeBands: bands, events: Array(events.reversed().lazy.filter { $0.end >= start && $0.start <= now }.prefix(100)),
                days: allDays)
        }
        return TelemetrySnapshot(ranges: ranges, calendar: calendar)
    }
}
