import Foundation
import WattsUpCore

enum StorageAction: String { case rebuild, install, start, stop, uninstall, retention, logs, threshold }

enum StorageError: LocalizedError {
    case scriptUnavailable, customDirectory, command(String)
    var errorDescription: String? {
        switch self {
        case .scriptUnavailable: "Open the packaged WattsUp app to manage the system daemon."
        case .customDirectory: "Administrator actions are available for the default system data directory."
        case .command(let message): message
        }
    }
}

struct StorageReport: Sendable {
    let samples: Int64
    let logs: Int64
    let cache: Int64
    let metadata: Int64
    let fileCount: Int
    let first: String?
    let last: String?
    let config: CollectorConfiguration
    let installed: Bool
    let loaded: Bool
    let isSystem: Bool
    var total: Int64 { samples + logs + cache + metadata }
}

actor StorageService {
    func scan(store: PowerStore, cache: URL) throws -> StorageReport {
        func size(_ url: URL) -> Int64 {
            let sizes = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey])
            return Int64(sizes?.totalFileAllocatedSize ?? sizes?.fileAllocatedSize ?? sizes?.fileSize ?? 0)
        }
        let files = try store.sampleFiles()
        let dir = store.dataDir
        let isSystem = dir == PowerStore.systemDirectory
        let installed = isSystem && FileManager.default.isExecutableFile(atPath: "/usr/local/bin/wattsup-daemon")
        let loaded = installed && (try? run("/bin/launchctl", ["print", "system/com.wattsup.daemon"], quiet: true)) != nil
        return StorageReport(samples: files.reduce(0) { $0 + size($1) },
            logs: size(dir.appendingPathComponent("daemon.log")) + size(dir.appendingPathComponent("daemon.err.log")),
            cache: size(cache),
            metadata: size(dir.appendingPathComponent("summary.json")) + size(dir.appendingPathComponent("config.json")),
            fileCount: files.count, first: files.first?.deletingPathExtension().lastPathComponent,
            last: files.last?.deletingPathExtension().lastPathComponent, config: store.configuration(),
            installed: installed, loaded: loaded, isSystem: isSystem)
    }

    func admin(_ action: StorageAction, argument: String) throws {
        guard let script = Bundle.main.url(forResource: "manage-daemon", withExtension: "sh"),
              let binary = Bundle.main.url(forResource: "wattsup-daemon", withExtension: nil)
        else { throw StorageError.scriptUnavailable }
        let command = """
        on run argv
            set cmd to "/bin/bash " & quoted form of (item 1 of argv) & " " & quoted form of (item 2 of argv) & " " & quoted form of (item 3 of argv) & " " & quoted form of (item 4 of argv)
            do shell script cmd with administrator privileges
        end run
        """
        try run("/usr/bin/osascript", ["-e", command, script.path, action.rawValue, binary.path, argument])
    }

    private func run(_ executable: String, _ arguments: [String], quiet: Bool = false) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = quiet ? FileHandle.nullDevice : errors
        try process.run()
        let data = quiet ? Data() : errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let string = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw StorageError.command(string.isEmpty ? "The command failed (\(process.terminationStatus))." : string)
        }
    }
}
