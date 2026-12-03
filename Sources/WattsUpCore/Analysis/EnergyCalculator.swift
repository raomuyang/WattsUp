import Foundation

public struct DomainPower: Codable, Equatable, Sendable {
    public var cpu = 0.0
    public var gpu = 0.0
    public var ane = 0.0
    public var dram = 0.0
    public var other = 0.0

    public init(cpu: Double = 0, gpu: Double = 0, ane: Double = 0, dram: Double = 0, other: Double = 0) {
        self.cpu = cpu
        self.gpu = gpu
        self.ane = ane
        self.dram = dram
        self.other = other
    }

    public var total: Double { cpu + gpu + ane + dram + other }
    public var breakdown: [String: Double] { ["CPU": cpu, "GPU": gpu, "ANE": ane, "DRAM": dram, "Other": other] }
    public static func + (lhs: Self, rhs: Self) -> Self {
        Self(cpu: lhs.cpu + rhs.cpu, gpu: lhs.gpu + rhs.gpu, ane: lhs.ane + rhs.ane,
             dram: lhs.dram + rhs.dram, other: lhs.other + rhs.other)
    }

    public static func * (lhs: Self, rhs: Double) -> Self {
        Self(cpu: lhs.cpu * rhs, gpu: lhs.gpu * rhs, ane: lhs.ane * rhs, dram: lhs.dram * rhs, other: lhs.other * rhs)
    }
}

public struct SamplePoint: Codable, Equatable, Sendable, Identifiable {
    public var id: Date { timestamp }
    public let timestamp: Date
    public let watts: DomainPower
    public var totalW: Double { watts.total }

    public init(timestamp: Date, watts: DomainPower) {
        self.timestamp = timestamp
        self.watts = watts
    }

    public init(_ sample: PowerSample) {
        self.init(timestamp: sample.timestamp, watts: DomainPower(
            cpu: sample.resolvedCPUPowerMW / 1000, gpu: (sample.gpuPowerMW ?? 0) / 1000,
            ane: (sample.anePowerMW ?? 0) / 1000, dram: (sample.dramPowerMW ?? 0) / 1000,
            other: sample.resolvedOtherPowerMW / 1000
        ))
    }
}

public struct WallPowerModel: Equatable, Sendable {
    public let baselineW: Double
    public let efficiency: Double

    public init(baselineW: Double = Self.platformBaseline(), efficiency: Double = 0.88) {
        self.baselineW = baselineW.isFinite ? max(0, baselineW) : 0
        self.efficiency = efficiency.isFinite ? min(1, max(0.01, efficiency)) : 0.88
    }

    public func power(_ socW: Double) -> Double { (socW + baselineW) / efficiency }
    public func energy(_ socWh: Double, activeSeconds: Double) -> Double {
        (socWh + baselineW * activeSeconds / 3600) / efficiency
    }

    public static func platformBaseline() -> Double {
        var size = 0
        if sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 {
            var model = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.model", &model, &size, nil, 0) == 0 {
                return platformBaseline(model: String(cString: model))
            }
        }
        return 3.5
    }

    public static func platformBaseline(model: String) -> Double {
        let air = ["Mac14,2", "Mac14,15", "Mac15,12", "Mac15,13", "Mac16,12", "Mac16,13", "Mac17,3", "Mac17,4"]
        let pro = ["Mac14,5", "Mac14,6", "Mac14,7", "Mac14,9", "Mac14,10",
                   "Mac15,3", "Mac15,6", "Mac15,7", "Mac15,8", "Mac15,9", "Mac15,10", "Mac15,11",
                   "Mac16,1", "Mac16,5", "Mac16,6", "Mac16,7", "Mac16,8",
                   "Mac17,2", "Mac17,6", "Mac17,7", "Mac17,8", "Mac17,9"]
        let studio = ["Mac13,1", "Mac13,2", "Mac14,13", "Mac14,14", "Mac15,14", "Mac16,9"]
        if model.hasPrefix("MacBookAir") || air.contains(model) { return 2.5 }
        if model.hasPrefix("MacBookPro") || pro.contains(model) { return 4.5 }
        if model.hasPrefix("MacStudio") || studio.contains(model) { return 8 }
        return 3.5
    }
}

public struct PowerBucket: Codable, Equatable, Sendable {
    public var sampleCount = 0
    public var activeSeconds = 0.0
    public var gapCount = 0
    public var minW: Double?
    public var maxW: Double?
    public var energy = DomainPower()
    public var energyWh: Double { energy.total }
    public var averageW: Double { activeSeconds > 0 ? energyWh * 3600 / activeSeconds : 0 }

    public init() {}

    mutating func observe(_ point: SamplePoint) {
        sampleCount += 1
        minW = min(minW ?? point.totalW, point.totalW)
        maxW = max(maxW ?? point.totalW, point.totalW)
    }

    mutating func integrate(_ energy: DomainPower, seconds: Double) {
        self.energy = self.energy + energy
        activeSeconds += seconds
    }

    public mutating func merge(_ bucket: Self) {
        if let value = bucket.minW { minW = min(minW ?? value, value) }
        if let value = bucket.maxW { maxW = max(maxW ?? value, value) }
        sampleCount += bucket.sampleCount
        gapCount += bucket.gapCount
        integrate(bucket.energy, seconds: bucket.activeSeconds)
    }

    public func summary(from: Date, to: Date, wall: WallPowerModel) -> EnergySummary? {
        guard sampleCount > 0 else { return nil }
        return EnergySummary(periodStart: from, periodEnd: to, sampleCount: sampleCount,
                             avgPowerW: averageW, peakPowerW: maxW ?? 0, minPowerW: minW ?? 0,
                             energyWh: energyWh, estimatedWallEnergyWh: wall.energy(energyWh, activeSeconds: activeSeconds),
                             componentEnergyWh: energy.breakdown)
    }
}

public enum EnergyCalculator {
    public static func gapThreshold(interval: Double) -> Double { max(30, interval * 5) }

    public static func lastHourStart(at now: Date) -> Date {
        Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60 - 3600)
    }

    /// Aggregate sorted samples. A preceding point can contribute the
    /// interpolated part of a valid interval inside the requested range.
    public static func aggregate(_ points: ArraySlice<SamplePoint>, interval: Double = 5,
                                 from start: Date = .distantPast, through end: Date = .distantFuture) -> PowerBucket {
        var result = PowerBucket()
        var previous: SamplePoint?
        for point in points {
            if point.timestamp > end { break }
            if let prior = previous, point.timestamp <= prior.timestamp { continue }
            defer { previous = point }
            guard point.timestamp >= start else { continue }
            result.observe(point)
            guard let prior = previous else { continue }
            let duration = point.timestamp.timeIntervalSince(prior.timestamp)
            if duration <= gapThreshold(interval: interval) {
                let clipped = max(start, prior.timestamp)
                let active = point.timestamp.timeIntervalSince(clipped)
                let weight = clipped.timeIntervalSince(prior.timestamp) / duration
                let boundary = prior.watts * (1 - weight) + point.watts * weight
                result.integrate((boundary + point.watts) * (active / 7200), seconds: active)
            } else {
                result.gapCount += 1
            }
        }
        return result
    }

    public static func fresh(_ date: Date?, now: Date = Date(), interval: Double = 5) -> Bool {
        guard let date else { return false }
        let age = now.timeIntervalSince(date)
        return age >= 0 && age <= max(30, interval * 3)
    }
}
