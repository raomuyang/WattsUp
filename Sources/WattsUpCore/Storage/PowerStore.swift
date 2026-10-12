import Foundation

/// Append-only JSONL storage with daily file rotation.
///
/// Directory layout:
///   dataDir/
///     samples/
///       2026-10-12.jsonl      ← one file per day, each line is a PowerSample
///     summary.json            ← latest EnergySummary (app reads this)
///
/// The app/widget reads all .jsonl files in the time range it needs.
/// A background cleanup removes files older than the retention window.
public final class PowerStore: @unchecked Sendable {
    private let dataDir: URL
    private let samplesDir: URL
    private let summaryFile: URL
    public let retentionDays: Int

    /// PSU efficiency factor for wall-outlet estimation.
    /// Mac Mini M4 idle ~7W, load ~65W; typical PSU efficiency ~88%.
    public let psuEfficiency: Double

    public init(dataDir: URL, retentionDays: Int = 30, psuEfficiency: Double = 0.88) {
        self.dataDir = dataDir
        self.samplesDir = dataDir.appendingPathComponent("samples", isDirectory: true)
        self.summaryFile = dataDir.appendingPathComponent("summary.json")
        self.retentionDays = retentionDays
        self.psuEfficiency = psuEfficiency

        try? FileManager.default.createDirectory(
            at: samplesDir, withIntermediateDirectories: true
        )
    }

    // MARK: - Write

    public func append(_ sample: PowerSample) throws {
        let fileURL = currentFileURL(for: sample.timestamp)
        let line = try PowerSample.jsonEncoder.encode(sample)
        let lineStr = String(data: line, encoding: .utf8)! + "\n"

        let handle = try FileHandle(forWritingTo: fileURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(lineStr.utf8))
        try handle.close()
    }

    public func currentFileURL(for date: Date) -> URL {
        fileURL(forDayKey: dayKey(for: date))
    }

    public func fileURL(forDayKey key: String) -> URL {
        samplesDir.appendingPathComponent(key + ".jsonl")
    }

    /// `yyyy-MM-dd` key for a date, matching the on-disk filename.
    public func dayKey(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        return formatter.string(from: date)
    }

    /// Ensure today's file exists (create empty if needed so append works).
    public func ensureFileExists(for date: Date) throws {
        let url = currentFileURL(for: date)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
    }

    // MARK: - Read

    public func readSamples(from: Date, to: Date) throws -> [PowerSample] {
        var samples: [PowerSample] = []
        let files = try sampleFilesInRange(from: from, to: to)

        for fileURL in files {
            let content = try String(contentsOf: fileURL, encoding: .utf8)
            for line in content.split(separator: "\n") {
                guard let data = String(line).data(using: .utf8),
                      let sample = try? PowerSample.jsonDecoder.decode(PowerSample.self, from: data)
                else { continue }
                if sample.timestamp >= from && sample.timestamp <= to {
                    samples.append(sample)
                }
            }
        }
        return samples.sorted { $0.timestamp < $1.timestamp }
    }

    // MARK: - Incremental read

    /// Read only the lines appended to a day's file after `offset`.
    ///
    /// The daemon appends one short line every few seconds, so a reader that
    /// re-parses the whole file each tick does O(n) work per O(1) update. This
    /// turns a 2-second poll over a 30-day history from ~126k JSON decodes into
    /// one or two.
    ///
    /// Never advances past an unterminated final line: the daemon may be
    /// mid-write, and consuming a partial JSON object would both lose a sample
    /// and fail to parse. The caller stores the returned offset and passes it
    /// back next time.
    public func readAppendedSamples(dayKey: String, sinceOffset offset: Int64)
        -> (samples: [PowerSample], offset: Int64)
    {
        let url = fileURL(forDayKey: dayKey)
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            // File not created yet — nothing new, offset stays put.
            return ([], max(0, offset))
        }
        defer { try? handle.close() }

        let size: Int64
        do { size = Int64(try handle.seekToEnd()) } catch { return ([], max(0, offset)) }

        // File shrank (deleted, truncated, restored): resynchronise from scratch.
        var start = offset
        if size < start { start = 0 }
        if size == start { return ([], start) }

        do {
            try handle.seek(toOffset: UInt64(start))
            guard let data = try handle.readToEnd(), !data.isEmpty else { return ([], start) }

            // Consume complete lines only.
            guard let lastNewline = data.lastIndex(of: UInt8(ascii: "\n")) else {
                return ([], start)
            }
            let consumed = data[data.startIndex...lastNewline]
            let newOffset = start + Int64(data.distance(from: data.startIndex, to: lastNewline) + 1)

            var samples: [PowerSample] = []
            for line in consumed.split(separator: UInt8(ascii: "\n")) {
                guard let sample = try? PowerSample.jsonDecoder.decode(PowerSample.self, from: Data(line))
                else { continue }
                samples.append(sample)
            }
            samples.sort { $0.timestamp < $1.timestamp }
            return (samples, newOffset)
        } catch {
            return ([], start)
        }
    }

    /// Bulk-load a window as compact points, decoding straight into `SamplePoint`.
    ///
    /// Used once at startup. Materialising 47k `PowerSample`s (two dictionaries
    /// each) just to discard all but five scalars costs tens of megabytes.
    public func readPoints(from: Date, to: Date) -> [SamplePoint] {
        var points: [SamplePoint] = []
        let files = (try? sampleFilesInRange(from: from, to: to)) ?? []

        for fileURL in files {
            guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            for line in content.split(separator: "\n", omittingEmptySubsequences: true) {
                guard let data = String(line).data(using: .utf8),
                      let sample = try? PowerSample.jsonDecoder.decode(PowerSample.self, from: data)
                else { continue }
                if sample.timestamp >= from && sample.timestamp <= to {
                    points.append(SamplePoint(sample))
                }
            }
        }
        points.sort { $0.timestamp < $1.timestamp }
        return points
    }

    /// Byte size of a day's file, used to seed the incremental offset after a
    /// bulk load so the next poll only reads what arrives afterwards.
    public func fileSize(dayKey: String) -> Int64 {
        let url = fileURL(forDayKey: dayKey)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    // MARK: - Summary

    /// Read a window and summarise it. Used by the daemon and the widget, which
    /// poll infrequently enough that a full re-read is acceptable.
    ///
    /// The menu-bar app does *not* use this — it keeps an incremental buffer and
    /// calls `EnergyCalculator` directly. See `SampleReader`.
    ///
    /// - Parameter persist: write the result to `summary.json`. Off by default:
    ///   the data directory is owned by root, so a user-level app cannot write
    ///   there, and a failed atomic write per poll was pure overhead.
    public func computeSummary(from: Date, to: Date, persist: Bool = false) throws -> EnergySummary {
        let points = readPoints(from: from, to: to)
        let summary = EnergyCalculator.summary(
            of: ArraySlice(points), periodStart: from, periodEnd: to,
            psuEfficiency: psuEfficiency
        ) ?? EnergySummary(
            periodStart: from, periodEnd: to, sampleCount: points.count,
            avgPowerW: 0, peakPowerW: 0, minPowerW: 0,
            energyWh: 0, estimatedWallEnergyWh: 0, componentEnergyWh: [:]
        )

        if persist {
            let data = try PowerSample.jsonEncoder.encode(summary)
            try data.write(to: summaryFile, options: .atomic)
        }
        return summary
    }

    // MARK: - Cleanup

    public func removeExpiredFiles() throws {
        let cutoff = Calendar.current.date(
            byAdding: .day, value: -retentionDays, to: Date()
        )!
        let files = try FileManager.default.contentsOfDirectory(
            at: samplesDir,
            includingPropertiesForKeys: [.creationDateKey]
        )
        for file in files where file.pathExtension == "jsonl" {
            let attrs = try file.resourceValues(forKeys: [.creationDateKey])
            if let created = attrs.creationDate, created < cutoff {
                try FileManager.default.removeItem(at: file)
            }
        }
    }

    // MARK: - Private helpers

    private func sampleFilesInRange(from: Date, to: Date) throws -> [URL] {
        let allFiles = try FileManager.default.contentsOfDirectory(
            at: samplesDir, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "jsonl" }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current

        let fromStr = formatter.string(from: from)
        let toStr = formatter.string(from: to)

        return allFiles.filter { url in
            let name = url.deletingPathExtension().lastPathComponent
            return name >= fromStr && name <= toStr
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
