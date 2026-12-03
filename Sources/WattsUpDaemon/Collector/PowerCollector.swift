import Foundation
import Darwin
import WattsUpCore

/// All state is owned by the daemon's main dispatch queue.
final class PowerCollector {
    private let store: PowerStore
    private let defaultInterval: Int
    private let debug: Bool
    private let parser = PowerParser()
    private var config: CollectorConfiguration
    private var process: Process?
    private var output: FileHandle?
    private var buffer = Data()
    private var propertyList = PowerPropertyListStream()
    private var prefersText = false
    private var emptySessions = 0
    private var flush: DispatchWorkItem?
    private var runningSince = Date()
    private var lastFrame: Date?
    private var backoff = 1
    private var points: [SamplePoint]
    private var lastCleanup: Date?
    private var lastWritten: Date?
    private var stopped = false

    private static let header = Data("*** Sampled system activity".utf8)

    init(store: PowerStore, interval: Int, debug: Bool) {
        self.store = store
        self.defaultInterval = interval
        self.debug = debug
        self.config = store.configuration(defaultInterval: interval)
        let now = Date()
        self.points = store.readPoints(from: now.addingTimeInterval(-86700), to: now)
    }

    func start() {
        guard !stopped, process == nil else { return }
        let child = Process()
        let pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/powermetrics")
        child.arguments = ["--samplers", "cpu_power", "-i", String(config.intervalSeconds * 1000), "-b", "0",
                           "--format", prefersText ? "text" : "plist"]
        propertyList = PowerPropertyListStream()
        buffer.removeAll(keepingCapacity: true)
        flush?.cancel()
        child.standardOutput = pipe
        child.standardError = FileHandle.standardError
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [weak self] stream in
            let bytes = stream.availableData
            if bytes.isEmpty { stream.readabilityHandler = nil }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.output === stream else { return }
                if bytes.isEmpty {
                    self.finishFrame()
                } else {
                    self.receive(bytes)
                }
            }
        }
        child.terminationHandler = { [weak self] child in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.process === child else { return }
                self.finishFrame()
                self.output?.readabilityHandler = nil
                self.output = nil
                self.process = nil
                if self.lastFrame == nil {
                    self.emptySessions += 1
                    if self.emptySessions == 2 { self.prefersText = true }
                }
                if !self.stopped {
                    self.retry("powermetrics exited (\(child.terminationStatus))")
                }
            }
        }
        do {
            try child.run()
            process = child
            output = handle
            runningSince = Date()
            lastFrame = nil
        } catch {
            handle.readabilityHandler = nil
            retry("Could not start powermetrics: \(error.localizedDescription)")
        }
    }

    private func retry(_ message: String) {
        fputs("WattsUp: \(message)\n", stderr)
        let delay = backoff
        backoff = min(60, delay * 2)
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(delay)) { [weak self] in self?.start() }
    }

    private func receive(_ bytes: Data) {
        if !prefersText {
            for frame in propertyList.receive(bytes) {
                if let sample = parser.parsePropertyList(frame) { record(sample) }
            }
            return
        }
        buffer.append(bytes)
        if let first = buffer.range(of: Self.header) {
            if first.lowerBound > buffer.startIndex { buffer.removeSubrange(..<first.lowerBound) }
            while let next = buffer.range(of: Self.header, in: buffer.index(buffer.startIndex, offsetBy: Self.header.count)..<buffer.endIndex) {
                consume(buffer.prefix(upTo: next.lowerBound))
                buffer.removeSubrange(..<next.lowerBound)
            }
        }
        if buffer.count > 512 * 1024 { buffer.removeAll() }
        flush?.cancel()
        // Unbuffered text has a header at frame start. A short quiet window
        // after the final complete line lets us publish without a full sample lag.
        let item = DispatchWorkItem { [weak self] in self?.finishFrame() }
        flush = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150), execute: item)
    }

    private func finishFrame() {
        guard buffer.starts(with: Self.header), buffer.last == 10 else { return }
        if consume(buffer) { buffer.removeAll(keepingCapacity: true) }
    }

    @discardableResult
    private func consume(_ data: Data) -> Bool {
        let now = Date()
        let sample = parser.parse(String(decoding: data, as: UTF8.self), timestamp: now)
        guard sample.packagePowerMW != nil || !sample.cpuClusters.isEmpty || sample.gpuPowerMW != nil
            || sample.anePowerMW != nil || sample.dramPowerMW != nil else { return false }
        record(sample)
        return true
    }

    private func record(_ sample: PowerSample) {
        let now = Date()
        lastFrame = now
        if let last = points.last, sample.timestamp <= last.timestamp { return }
        emptySessions = 0
        backoff = 1
        do {
            try store.append(sample)
            points.append(SamplePoint(sample))
            if debug { print(String(format: "SoC %.3f W · CPU %.3f W", sample.totalSoCPowerW, sample.resolvedCPUPowerMW / 1000)) }
        } catch {
            fputs("WattsUp: Could not append sample: \(error.localizedDescription)\n", stderr)
        }
    }

    func maintain(now: Date = Date(), force: Bool = false) {
        let latest = store.configuration(defaultInterval: defaultInterval)
        let intervalChanged = latest.intervalSeconds != config.intervalSeconds
        let retentionChanged = latest.retentionDays != config.retentionDays
        config = latest
        if let process, intervalChanged || now.timeIntervalSince(lastFrame ?? runningSince) > Double(max(45, config.intervalSeconds * 3)) {
            kill(process.processIdentifier, SIGKILL)
        }

        if force || retentionChanged || now.timeIntervalSince(lastCleanup ?? .distantPast) >= 3600 {
            lastCleanup = now
            do {
                try store.removeExpiredFiles(retentionDays: config.retentionDays, now: now)
                for name in ["daemon.log", "daemon.err.log"] {
                    let file = store.dataDir.appendingPathComponent(name)
                    let attrs = try? file.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
                    if attrs?.isRegularFile == true, attrs?.isSymbolicLink != true,
                       (attrs?.fileSize ?? 0) > 2 * 1024 * 1024 {
                        let handle = try FileHandle(forWritingTo: file)
                        defer { try? handle.close() }
                        // Keep launchd's open descriptor on the same inode.
                        try handle.truncate(atOffset: 0)
                    }
                }
            } catch {
                fputs("WattsUp: Maintenance failed: \(error.localizedDescription)\n", stderr)
            }
        }

        if force || now.timeIntervalSince(lastWritten ?? .distantPast) >= 60 {
            lastWritten = now
            let day = now.addingTimeInterval(-86400)
            let hour = EnergyCalculator.lastHourStart(at: now)
            let recent = now.addingTimeInterval(-600)
            let interval = Double(config.intervalSeconds)
            let margin = EnergyCalculator.gapThreshold(interval: interval)
            points = Array(points.drop(while: { $0.timestamp < day.addingTimeInterval(-margin) }))
            let sparkline = points.suffix(from: points.firstIndex(where: { $0.timestamp >= recent }) ?? points.endIndex)
            let step = max(1, Int(ceil(Double(sparkline.count) / 60)))
            var sampled = sparkline.enumerated().compactMap { $0.offset % step == 0 ? $0.element : nil }
            if let last = sparkline.last, sampled.last != last { sampled.append(last) }
            let lastHour = points.drop(while: { $0.timestamp < hour.addingTimeInterval(-margin) })
            do {
                try store.writeSummary(CollectorSummary(generated: now, intervalSeconds: config.intervalSeconds,
                    sparkline: sampled, lastHour: EnergyCalculator.aggregate(lastHour, interval: interval, from: hour, through: now),
                    lastDay: EnergyCalculator.aggregate(points[...], interval: interval, from: day, through: now)))
            } catch {
                fputs("WattsUp: Could not write summary: \(error.localizedDescription)\n", stderr)
            }
        }
    }

    func stop() {
        stopped = true
        flush?.cancel()
        output?.readabilityHandler = nil
        if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}
