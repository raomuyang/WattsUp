import Foundation

// MARK: - Single power sample from one powermetrics interval

public struct PowerSample: Codable, Identifiable {
    public var id: Date { timestamp }
    public let timestamp: Date

    // CPU cluster power (milliwatts)
    public var cpuClusters: [String: Double]

    // GPU power (milliwatts)
    public var gpuPowerMW: Double?

    // ANE power (milliwatts)
    public var anePowerMW: Double?

    // DRAM power (milliwatts)
    public var dramPowerMW: Double?

    // Total package power if reported directly (milliwatts)
    public var packagePowerMW: Double?

    // Any additional power domains discovered by parser (milliwatts)
    public var extraPower: [String: Double]

    public init(
        timestamp: Date,
        cpuClusters: [String: Double],
        gpuPowerMW: Double? = nil,
        anePowerMW: Double? = nil,
        dramPowerMW: Double? = nil,
        packagePowerMW: Double? = nil,
        extraPower: [String: Double] = [:]
    ) {
        self.timestamp = timestamp
        self.cpuClusters = cpuClusters
        self.gpuPowerMW = gpuPowerMW
        self.anePowerMW = anePowerMW
        self.dramPowerMW = dramPowerMW
        self.packagePowerMW = packagePowerMW
        self.extraPower = extraPower
    }

    // MARK: - Computed

    /// Sum of all known power domains (mW)
    public var totalSoCPowerMW: Double {
        let cpuClusterTotal = cpuClusters.values.reduce(0, +)
        let gpu = gpuPowerMW ?? 0
        let ane = anePowerMW ?? 0
        let dram = dramPowerMW ?? 0
        let extraTotal = extraPower.values.reduce(0, +)

        // If we have per-cluster CPU data, sum everything
        if cpuClusterTotal > 0 {
            return cpuClusterTotal + gpu + ane + dram + extraTotal
        }

        // On M4, per-cluster data is unavailable. "CPU Power" (packagePowerMW)
        // is the total CPU, so add GPU + ANE + DRAM on top.
        if let pkg = packagePowerMW {
            return pkg + gpu + ane + dram + extraTotal
        }

        // Fallback: just sum what we have
        return gpu + ane + dram + extraTotal
    }

    /// Total SoC power in watts
    public var totalSoCPowerW: Double { totalSoCPowerMW / 1000.0 }
}

// MARK: - Aggregated energy summary

public struct EnergySummary: Codable, Equatable {
    public let periodStart: Date
    public let periodEnd: Date
    public let sampleCount: Int

    /// Average power over the period (watts)
    public let avgPowerW: Double

    /// Peak power over the period (watts)
    public let peakPowerW: Double

    /// Minimum power over the period (watts)
    public let minPowerW: Double

    /// Total energy consumed (watt-hours)
    public let energyWh: Double

    /// Estimated wall-outlet energy with PSU efficiency factor (watt-hours)
    public let estimatedWallEnergyWh: Double

    /// Per-component breakdown (watt-hours)
    public let componentEnergyWh: [String: Double]

    public init(
        periodStart: Date, periodEnd: Date, sampleCount: Int,
        avgPowerW: Double, peakPowerW: Double, minPowerW: Double,
        energyWh: Double, estimatedWallEnergyWh: Double,
        componentEnergyWh: [String: Double]
    ) {
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.sampleCount = sampleCount
        self.avgPowerW = avgPowerW
        self.peakPowerW = peakPowerW
        self.minPowerW = minPowerW
        self.energyWh = energyWh
        self.estimatedWallEnergyWh = estimatedWallEnergyWh
        self.componentEnergyWh = componentEnergyWh
    }
}

// MARK: - Codable helpers

extension PowerSample {
    public static let jsonEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    public static let jsonDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
