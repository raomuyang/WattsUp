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

        let store = PowerStore(dataDir: URL(fileURLWithPath: args.dataDir, isDirectory: true))
        let collector = PowerCollector(store: store, interval: args.interval, debug: args.debug)

        let signals = [SIGINT, SIGTERM, SIGUSR1].map { code in
            signal(code, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: code, queue: .main)
            source.setEventHandler {
                if code == SIGUSR1 {
                    collector.maintain(force: true)
                } else {
                    collector.stop()
                    exit(0)
                }
            }
            source.resume()
            return source
        }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
        timer.setEventHandler { collector.maintain() }
        timer.resume()
        collector.maintain(force: true)
        collector.start()
        withExtendedLifetime((signals, timer)) { dispatchMain() }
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
                if i < argv.count, let v = Int(argv[i]) { args.interval = max(1, min(60, v)) }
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
                  --debug                 Log each sample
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
