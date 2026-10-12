import Foundation

/// Parses `powermetrics --samplers cpu_power` output on Apple Silicon.
///
/// The parser is intentionally lenient: it scans for known power-domain keywords
/// and extracts milliwatt values via regex. Unknown "… Power" lines are captured
/// into `extraPower` so new silicon blocks are not silently lost.
public final class PowerParser {

    // Matches lines like:  "E-Core Power: 1523 mW"
    //   group 1 = label,  group 2 = numeric value (with optional decimal)
    private let powerLineRegex = try! NSRegularExpression(
        pattern: #"^\s*(.+?Power)\s*:\s*([\d.]+)\s*mW"#,
        options: [.anchorsMatchLines]
    )

    // Known CPU cluster prefixes — anything matching these goes into cpuClusters
    private let cpuClusterPrefixes = [
        "E-Core", "P-Core", "E Cluster", "P Cluster",
        "CPU Performance", "CPU Efficiency",
    ]

    public init() {}

    public func parse(_ text: String, timestamp: Date = Date()) -> PowerSample {
        var cpuClusters: [String: Double] = [:]
        var gpuPowerMW: Double?
        var anePowerMW: Double?
        var dramPowerMW: Double?
        var packagePowerMW: Double?
        var extraPower: [String: Double] = [:]

        let range = NSRange(text.startIndex..., in: text)

        for match in powerLineRegex.matches(in: text, range: range) {
            guard
                let labelRange = Range(match.range(at: 1), in: text),
                let valueRange = Range(match.range(at: 2), in: text),
                let value = Double(text[valueRange])
            else { continue }

            let label = String(text[labelRange]).trimmingCharacters(in: .whitespaces)

            switch label {
            // Total CPU package
            case "CPU Power":
                packagePowerMW = value

            // GPU
            case let l where l == "GPU Power" || l == "GPU":
                gpuPowerMW = value

            // ANE
            case let l where l.contains("ANE") || l == "Neural Engine Power":
                anePowerMW = value

            // DRAM
            case let l where l.contains("DRAM") || l.contains("Memory"):
                dramPowerMW = value

            // CPU clusters
            case let l where isCPUCluster(l):
                cpuClusters[l] = value

            // Everything else — keep it so we don't lose data
            default:
                extraPower[label] = value
            }
        }

        return PowerSample(
            timestamp: timestamp,
            cpuClusters: cpuClusters,
            gpuPowerMW: gpuPowerMW,
            anePowerMW: anePowerMW,
            dramPowerMW: dramPowerMW,
            packagePowerMW: packagePowerMW,
            extraPower: extraPower
        )
    }

    private func isCPUCluster(_ label: String) -> Bool {
        cpuClusterPrefixes.contains(where: { label.hasPrefix($0) })
    }
}

// MARK: - Tests

#if DEBUG
extension PowerParser {
    public static func runSelfTest() {
        let sample = """
        === CPU Power ===
        CPU Power: 4521 mW
        E-Core Power: 1234 mW
        P-Core Power: 2987 mW

        === GPU Power ===
        GPU Power: 890 mW

        === ANE Power ===
        ANE Power: 150 mW

        === DRAM Power ===
        DRAM Power: 320 mW
        """

        let parser = PowerParser()
        let result = parser.parse(sample)

        assert(result.packagePowerMW == 4521, "CPU package power")
        assert(result.cpuClusters["E-Core Power"] == 1234, "E-Core")
        assert(result.cpuClusters["P-Core Power"] == 2987, "P-Core")
        assert(result.gpuPowerMW == 890, "GPU")
        assert(result.anePowerMW == 150, "ANE")
        assert(result.dramPowerMW == 320, "DRAM")
        print("[PowerParser] Self-test passed")
        print("  totalSoCPowerW = \(result.totalSoCPowerW)")
    }
}
#endif
