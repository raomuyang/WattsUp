import Darwin
import Foundation

public struct CollectorConfiguration: Codable, Equatable, Sendable {
    public var retentionDays: Int
    public var intervalSeconds: Int
    public var spikeThresholdW: Double

    public init(retentionDays: Int = 30, intervalSeconds: Int = 5, spikeThresholdW: Double = 8) {
        self.retentionDays = min(365, max(1, retentionDays))
        self.intervalSeconds = min(60, max(1, intervalSeconds))
        self.spikeThresholdW = spikeThresholdW.isFinite ? max(0.1, spikeThresholdW) : 8
    }

    private enum CodingKeys: String, CodingKey { case retentionDays, intervalSeconds, spikeThresholdW }

    public init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        self.init(retentionDays: try keys.decodeIfPresent(Int.self, forKey: .retentionDays) ?? 30,
                  intervalSeconds: try keys.decodeIfPresent(Int.self, forKey: .intervalSeconds) ?? 5,
                  spikeThresholdW: try keys.decodeIfPresent(Double.self, forKey: .spikeThresholdW) ?? 8)
    }
}

public struct CollectorSummary: Codable, Sendable {
    public var version = 2
    public let generated: Date
    public let intervalSeconds: Int
    public let sparkline: [SamplePoint]
    public let lastHour: PowerBucket
    public let lastDay: PowerBucket

    public init(generated: Date, intervalSeconds: Int, sparkline: [SamplePoint],
                lastHour: PowerBucket, lastDay: PowerBucket) {
        self.generated = generated
        self.intervalSeconds = intervalSeconds
        self.sparkline = sparkline
        self.lastHour = lastHour
        self.lastDay = lastDay
    }
}

public struct PowerStore: Sendable {
    public static let systemDirectory = URL(fileURLWithPath: "/Library/Application Support/WattsUp", isDirectory: true)

    public static var preferredDirectory: URL {
        let path = UserDefaults.standard.string(forKey: "wattsUpDataDir")
            ?? UserDefaults.standard.string(forKey: "powerMonitorDataDir")
        return path.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? systemDirectory
    }

    public let dataDir: URL
    public var samplesDir: URL { dataDir.appendingPathComponent("samples", isDirectory: true) }
    private var summaryFile: URL { dataDir.appendingPathComponent("summary.json") }

    public init(dataDir: URL) { self.dataDir = dataDir }

    public func configuration(defaultInterval: Int = 5) -> CollectorConfiguration {
        let url = dataDir.appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(CollectorConfiguration.self, from: data)
        else { return CollectorConfiguration(intervalSeconds: defaultInterval) }
        return CollectorConfiguration(retentionDays: config.retentionDays,
                                      intervalSeconds: config.intervalSeconds, spikeThresholdW: config.spikeThresholdW)
    }

    public func append(_ sample: PowerSample) throws {
        let url = samplesDir.appendingPathComponent(dayKey(for: sample.timestamp) + ".jsonl")
        var line = try PowerSample.jsonEncoder.encode(sample)
        line.append(10)
        if !FileManager.default.fileExists(atPath: samplesDir.path) {
            try FileManager.default.createDirectory(at: samplesDir, withIntermediateDirectories: true)
        }
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o644)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try handle.write(contentsOf: line)
    }

    public func sampleFiles() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: samplesDir.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: samplesDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            .filter { file in
                guard file.pathExtension == "jsonl",
                      file.deletingPathExtension().lastPathComponent.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil,
                      let attrs = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                else { return false }
                return attrs.isRegularFile == true && attrs.isSymbolicLink != true
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    public func removeExpiredFiles(retentionDays: Int, now: Date = Date()) throws {
        let current = Calendar.current
        guard let cutoff = current.date(byAdding: .day, value: 1 - max(1, retentionDays), to: now) else { return }
        let earliest = dayKey(for: cutoff)
        for file in try sampleFiles() where file.deletingPathExtension().lastPathComponent < earliest {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// Consume complete newline-terminated records only. A writer may still own the last line.
    func scan(_ file: URL, from offset: UInt64 = 0, limit: UInt64? = nil,
              visit: (SamplePoint) -> Void) throws -> UInt64 {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        let decoder = PowerSample.jsonDecoder
        var pending = Data()
        var consumed = offset
        var read = offset
        while limit.map({ read < $0 }) ?? true {
            let count = limit.map { Int(min($0 - read, 64 * 1024)) } ?? 64 * 1024
            guard let bytes = try handle.read(upToCount: count), !bytes.isEmpty else { break }
            pending.append(bytes)
            read += UInt64(bytes.count)
            guard let end = pending.lastIndex(of: 10) else { continue }
            let block = pending.prefix(through: end)
            for line in block.split(separator: 10) {
                if let sample = try? decoder.decode(PowerSample.self, from: Data(line)) {
                    visit(SamplePoint(sample))
                }
            }
            consumed += UInt64(block.count)
            pending = Data(pending.suffix(from: end + 1))
        }
        return consumed
    }

    public func readPoints(from: Date, to: Date) -> [SamplePoint] {
        let calendar = Calendar.current
        let lower = dayKey(for: calendar.date(byAdding: .day, value: -1, to: from) ?? from)
        let upper = dayKey(for: calendar.date(byAdding: .day, value: 1, to: to) ?? to)
        var result: [SamplePoint] = []
        for file in (try? sampleFiles()) ?? [] {
            let filename = file.deletingPathExtension().lastPathComponent
            guard filename >= lower && filename <= upper else { continue }
            _ = try? scan(file) { point in
                if point.timestamp >= from && point.timestamp <= to { result.append(point) }
            }
        }
        return result.sorted { $0.timestamp < $1.timestamp }
    }

    public func latestPoints(count: Int = 6, now: Date = Date()) -> [SamplePoint] {
        let calendar = Calendar.current
        let days = Set([-1, 0, 1].compactMap {
            calendar.date(byAdding: .day, value: $0, to: now).map { dayKey(for: $0, calendar: calendar) }
        })
        var result: [SamplePoint] = []
        for day in days {
            let file = samplesDir.appendingPathComponent(day + ".jsonl")
            guard let handle = try? FileHandle(forReadingFrom: file) else { continue }
            defer { try? handle.close() }
            guard let size = try? handle.seekToEnd(),
                  (try? handle.seek(toOffset: size > 16384 ? size - 16384 : 0)) != nil,
                  let bytes = try? handle.read(upToCount: 16384),
                  let end = bytes.lastIndex(of: 10) else { continue }
            let decoder = PowerSample.jsonDecoder
            for line in bytes.prefix(upTo: end).split(separator: 10).reversed().prefix(count) {
                if let sample = try? decoder.decode(PowerSample.self, from: Data(line)), sample.timestamp <= now {
                    result.append(SamplePoint(sample))
                }
            }
        }
        return Array(result.sorted { $0.timestamp < $1.timestamp }.suffix(count))
    }

    public func writeSummary(_ summary: CollectorSummary) throws {
        try PowerSample.jsonEncoder.encode(summary).write(to: summaryFile, options: .atomic)
    }

    public func readSummary() -> CollectorSummary? {
        guard let data = try? Data(contentsOf: summaryFile),
              let summary = try? PowerSample.jsonDecoder.decode(CollectorSummary.self, from: data),
              summary.version == 2 else { return nil }
        return summary
    }
}
