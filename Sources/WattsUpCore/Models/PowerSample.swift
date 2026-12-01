import Foundation

// MARK: - Single power sample from one powermetrics interval

public struct PowerSample: Codable, Identifiable, Sendable {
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

    // Historical JSON key for the CPU domain total (milliwatts)
    public var packagePowerMW: Double?

    public var combinedPowerMW: Double?

    // Any additional power domains discovered by parser (milliwatts)
    public var extraPower: [String: Double]

    public init(
        timestamp: Date,
        cpuClusters: [String: Double],
        gpuPowerMW: Double? = nil,
        anePowerMW: Double? = nil,
        dramPowerMW: Double? = nil,
        packagePowerMW: Double? = nil,
        extraPower: [String: Double] = [:],
        combinedPowerMW: Double? = nil
    ) {
        self.timestamp = timestamp
        self.cpuClusters = cpuClusters
        self.gpuPowerMW = gpuPowerMW
        self.anePowerMW = anePowerMW
        self.dramPowerMW = dramPowerMW
        self.packagePowerMW = packagePowerMW
        self.extraPower = extraPower
        self.combinedPowerMW = combinedPowerMW
    }

    public var resolvedCPUPowerMW: Double {
        if let packagePowerMW { return packagePowerMW }
        // Older collectors misfiled hyphenated clusters under extraPower.
        var clusters = extraPower.filter { PowerParser.isCPUCluster($0.key) }
        clusters.merge(cpuClusters) { _, current in current }
        return PowerParser.cpuBreakdown(clusters)
    }

    public var resolvedOtherPowerMW: Double {
        extraPower.reduce(0) { sum, domain in
            sum + (PowerParser.isIndependent(domain.key, hasCPUTotal: packagePowerMW != nil) ? domain.value : 0)
        }
    }

    public var totalSoCPowerMW: Double {
        resolvedCPUPowerMW + (gpuPowerMW ?? 0) + (anePowerMW ?? 0)
            + (dramPowerMW ?? 0) + resolvedOtherPowerMW
    }

    public var totalSoCPowerW: Double { totalSoCPowerMW / 1000 }
}

// MARK: - Aggregated energy summary

public struct EnergySummary: Codable, Equatable, Sendable {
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

extension PowerSample {
    public static var jsonEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date))
        }
        return encoder
    }

    public static var jsonDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
                return date
            }
            return try Date.ISO8601FormatStyle().parse(value)
        }
        return decoder
    }
}
