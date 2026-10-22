import Foundation
import Darwin
import WattsUpCore

/// wattsup-daemon — privileged background collector for Apple Silicon power metrics.
///
/// Usage:
///   sudo wattsup-daemon [--interval 5] [--data-dir /Library/Application Support/WattsUp] [--debug]
///
/// The daemon runs `powermetrics --samplers cpu_power` continuously, parses the
/// output, and writes JSONL samples to disk. The menu-bar app and WidgetKit
/// extension read these files to display real-time and historical power data.
///
/// Signals:
///   SIGINT / SIGTERM — graceful shutdown
///   SIGUSR1          — recompute and flush summary.json

@main
struct PowerDaemon {
    static func main() {
        let args = parseArgs()

        print("""
        ╔══════════════════════════════════════════╗
        ║  WattsUp Daemon v0.1.0                   ║
        ║  Apple Silicon Power Monitor             ║
        ╚══════════════════════════════════════════╝
        """)

        // Verify we are running as root (required for powermetrics)
        if getuid() != 0 {
            fputs("ERROR: This daemon must be run as root (sudo).\n", stderr)
            exit(1)
        }

        // Verify powermetrics exists
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/powermetrics") else {
            fputs("ERROR: /usr/bin/powermetrics not found. Is this an Apple Silicon Mac?\n", stderr)
            exit(1)
        }

        #if DEBUG
        PowerParser.runSelfTest()
        #endif

        let dataDir = URL(fileURLWithPath: args.dataDir, isDirectory: true)
        let store = PowerStore(dataDir: dataDir)
        let collector = PowerCollector(store: store, intervalSec: args.interval)
        collector.debugMode = args.debug

        // Block signals so we can handle them via DispatchSource
        var sigset = sigset_t()
        sigemptyset(&sigset)
        sigaddset(&sigset, SIGINT)
        sigaddset(&sigset, SIGTERM)
        sigaddset(&sigset, SIGUSR1)
        pthread_sigmask(SIG_BLOCK, &sigset, nil)

        // SIGINT / SIGTERM → graceful shutdown
        let shutdownSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        let shutdownHandler: () -> Void = {
            collector.stop()
            print("\nShutdown complete.")
            exit(0)
        }
        shutdownSource.setEventHandler(handler: shutdownHandler)
        termSource.setEventHandler(handler: shutdownHandler)
        shutdownSource.resume()
        termSource.resume()

        // SIGUSR1 → recompute summary on demand
        let usr1Source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        usr1Source.setEventHandler {
            let now = Date()
            let oneHourAgo = now.addingTimeInterval(-3600)
            if let summary = try? store.computeSummary(from: oneHourAgo, to: now, persist: true) {
                let avg = String(format: "%.2f", summary.avgPowerW)
                let energy = String(format: "%.4f", summary.energyWh)
                print("[summary-on-demand] 1h: avg=\(avg)W  energy=\(energy)Wh")
            }
        }
        usr1Source.resume()

        // Start collection
        do {
            try collector.start()
        } catch {
            fputs("ERROR: Failed to start collector: \(error)\n", stderr)
            exit(1)
        }

        // Periodic summary computation (every 60s)
        let summaryTimer = DispatchSource.makeTimerSource(queue: .main)
        summaryTimer.schedule(deadline: .now() + 60, repeating: 60)
        summaryTimer.setEventHandler {
            let now = Date()
            for (label, seconds) in [("1h", 3600.0), ("24h", 86400.0)] {
                let from = now.addingTimeInterval(-seconds)
                if let summary = try? store.computeSummary(from: from, to: now) {
                    let avg = String(format: "%.2f", summary.avgPowerW)
                    let energy = String(format: "%.3f", summary.energyWh)
                    let wall = String(format: "%.3f", summary.estimatedWallEnergyWh)
                    print("[summary] \(label): avg=\(avg)W  soc_energy=\(energy)Wh  wall≈\(wall)Wh  samples=\(summary.sampleCount)")
                }
            }
            try? store.removeExpiredFiles()
        }
        summaryTimer.resume()

        log("Daemon running. Press Ctrl-C to stop.")
        dispatchMain()
    }

    private static func log(_ msg: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        print("[\(ts)] [daemon] \(msg)")
    }

    // MARK: - Argument parsing

    private struct Args {
        var interval = 5
        var dataDir = "/Library/Application Support/WattsUp"
        var debug = false
    }

    private static func parseArgs() -> Args {
        var args = Args()
        var i = 1  // skip argv[0]
        let argv = CommandLine.arguments
        while i < argv.count {
            switch argv[i] {
            case "--interval", "-i":
                i += 1
                if i < argv.count, let v = Int(argv[i]) { args.interval = max(1, v) }
            case "--data-dir", "-d":
                i += 1
                if i < argv.count { args.dataDir = argv[i] }
            case "--debug":
                args.debug = true
            case "--help", "-h":
                print("""
                Usage: wattsup-daemon [options]
                  --interval, -i <sec>    Sampling interval in seconds (default: 5)
                  --data-dir, -d <path>   Data directory (default: /Library/Application Support/WattsUp)
                  --debug                 Print raw powermetrics output
                  --help, -h              Show this help
                """)
                exit(0)
            default:
                fputs("Unknown argument: \(argv[i])\n", stderr)
                exit(1)
            }
            i += 1
        }
        return args
    }
}
