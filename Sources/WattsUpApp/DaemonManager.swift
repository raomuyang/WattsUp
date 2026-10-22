import Foundation
import WattsUpCore

/// Manages the WattsUp daemon lifecycle and auto-start configuration.
@MainActor
final class DaemonManager: ObservableObject {
    static let shared = DaemonManager()

    private let daemonPlistPath = "/Library/LaunchDaemons/com.wattsup.daemon.plist"
    private let daemonBinaryPath = "/usr/local/bin/wattsup-daemon"
    private let dataDir = "/Library/Application Support/WattsUp"

    @Published var isInstalled: Bool = false
    @Published var isRunning: Bool = false
    @Published var autoStart: Bool = false

    private init() {
        checkStatus()
    }

    func checkStatus() {
        isInstalled = FileManager.default.fileExists(atPath: daemonBinaryPath)
        autoStart = FileManager.default.fileExists(atPath: daemonPlistPath)
        isRunning = checkDaemonRunning()
    }

    private func checkDaemonRunning() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        task.arguments = ["-f", "wattsup-daemon"]

        let pipe = Pipe()
        task.standardOutput = pipe

        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            return false
        }
    }

    @Published var isInstalling: Bool = false
    @Published var installProgress: String = ""

    func installDaemon() async throws {
        isInstalling = true
        installProgress = "Installing daemon..."

        defer {
            isInstalling = false
            installProgress = ""
        }

        // Find the daemon binary in app bundle
        guard let bundlePath = Bundle.main.resourcePath else {
            throw DaemonError.notInstalled
        }

        let daemonBin = "\(bundlePath)/wattsup-daemon"
        let installScript = "\(bundlePath)/install-daemon.sh"

        guard FileManager.default.fileExists(atPath: daemonBin) else {
            throw DaemonError.notInstalled
        }

        // Run install script with admin privileges using osascript
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = [
            "-e",
            "do shell script \"\(installScript) \(daemonBin)\" with administrator privileges"
        ]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe

        try task.run()

        // Wait for completion with timeout
        let finished = task.waitUntilExit(timeout: 30)

        if !finished {
            task.terminate()
            throw DaemonError.installTimeout
        }

        if task.terminationStatus != 0 {
            let errorData = pipe.fileHandleForReading.readDataToEndOfFile()
            let errorMsg = String(data: errorData, encoding: .utf8) ?? "Unknown error"
            print("Install failed: \(errorMsg)")
            throw DaemonError.permissionDenied
        }

        installProgress = "Daemon installed successfully!"
        checkStatus()
    }

    func uninstallDaemon() async throws {
        // Unload the daemon
        let unloadTask = Process()
        unloadTask.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        unloadTask.arguments = ["unload", daemonPlistPath]
        try? unloadTask.run()
        unloadTask.waitUntilExit()

        // Remove plist
        try? FileManager.default.removeItem(atPath: daemonPlistPath)

        // Stop running daemon
        let killTask = Process()
        killTask.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killTask.arguments = ["wattsup-daemon"]
        try? killTask.run()
        killTask.waitUntilExit()

        checkStatus()
    }

    func startDaemon() async throws {
        guard isInstalled else {
            throw DaemonError.notInstalled
        }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        task.arguments = [daemonBinaryPath, "--interval", "5"]
        try task.run()

        try await Task.sleep(nanoseconds: 1_000_000_000) // Wait 1s
        checkStatus()
    }

    func stopDaemon() async throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["wattsup-daemon"]
        try task.run()
        task.waitUntilExit()

        try await Task.sleep(nanoseconds: 500_000_000) // Wait 0.5s
        checkStatus()
    }

    enum DaemonError: Error, LocalizedError {
        case notInstalled
        case permissionDenied
        case installTimeout

        var errorDescription: String? {
            switch self {
            case .notInstalled:
                return "Daemon binary not found. Please reinstall WattsUp."
            case .permissionDenied:
                return "Permission denied. Administrator privileges required."
            case .installTimeout:
                return "Installation timed out. Please try again."
            }
        }
    }
}

// MARK: - Process timeout extension

extension Process {
    func waitUntilExit(timeout: TimeInterval) -> Bool {
        let start = Date()
        while isRunning {
            if Date().timeIntervalSince(start) > timeout {
                return false
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }
}
