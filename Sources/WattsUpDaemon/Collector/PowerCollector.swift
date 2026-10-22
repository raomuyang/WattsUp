import Foundation
import WattsUpCore

/// Runs `powermetrics` as a subprocess and feeds parsed samples to the store.
///
/// Uses `-n 1` mode: spawn powermetrics for one sample, wait for it to exit,
/// process the output, then respawn. This avoids pipe buffering issues.
final class PowerCollector {
    private let parser = PowerParser()
    private let store: PowerStore
    private let intervalSec: Int
    private var process: Process?
    private var isRunning = false
    private var lastFileDate: String = ""

    /// Set to true to print raw powermetrics output to stdout for debugging.
    var debugMode = false

    init(store: PowerStore, intervalSec: Int = 5) {
        self.store = store
        self.intervalSec = intervalSec
    }

    // MARK: - Lifecycle

    func start() throws {
        guard !isRunning else { return }
        isRunning = true

        try store.ensureFileExists(for: Date())

        spawnOneSample()

        Self.log("Collector started (interval=\(intervalSec)s)")
    }

    /// Spawns powermetrics for a single sample. When it exits, the termination
    /// handler processes the output and respawns.
    private func spawnOneSample() {
        guard isRunning else { return }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/powermetrics")
        proc.arguments = [
            "--samplers", "cpu_power",
            "-i", "\(intervalSec * 1000)",
            "-n", "1",  // single sample then exit
        ]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        proc.terminationHandler = { [weak self, weak pipe] proc in
            guard let self = self else { return }

            // Read all output after process exits
            var output = ""
            if let pipe = pipe {
                let handle = pipe.fileHandleForReading
                // Read until EOF
                while true {
                    let data = handle.availableData
                    if data.isEmpty { break }
                    if let str = String(data: data, encoding: .utf8) {
                        output += str
                    }
                }
            }

            // Process the output
            if !output.isEmpty {
                self.handleOutput(output)
            }

            // Respawn after a short delay (avoid busy loop if powermetrics fails fast)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.spawnOneSample()
            }
        }

        do {
            try proc.run()
            self.process = proc
        } catch {
            Self.log("Failed to spawn powermetrics: \(error)")
            isRunning = false
        }
    }

    private func handleOutput(_ output: String) {
        // Check if this output contains power data
        guard output.contains("Power") else { return }

        let sample = parser.parse(output)
        do {
            // Handle midnight rollover
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            formatter.timeZone = .current
            let today = formatter.string(from: sample.timestamp)
            if today != lastFileDate {
                try store.ensureFileExists(for: sample.timestamp)
                lastFileDate = today
            }

            try store.append(sample)
            let total = String(format: "%.2f", sample.totalSoCPowerW)
            Self.log("Sample: SoC=\(total)W  cpu=\(sample.cpuClusters.keys.sorted().joined(separator: ","))")
        } catch {
            Self.log("Failed to store sample: \(error)")
        }
    }

    func stop() {
        isRunning = false
        process?.terminate()
        process = nil
        Self.log("Collector stopped")
    }

    // MARK: - Logging

    private static func log(_ msg: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        print("[\(ts)] [collector] \(msg)")
    }
}
