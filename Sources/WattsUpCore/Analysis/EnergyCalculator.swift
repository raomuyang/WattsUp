import Foundation

/// Compact, allocation-light projection of a `PowerSample`, used for aggregation.
///
/// A full `PowerSample` carries two dictionaries; keeping 30 days of them costs
/// tens of megabytes and makes every scan cache-hostile. Aggregation only needs
/// these five scalars, so the long-lived in-memory buffer stores `SamplePoint`
/// instead (~64 bytes each, contiguous, trivially SIMD-friendly).
public struct SamplePoint: Equatable, Sendable, Identifiable {
    public var id: TimeInterval { timestamp.timeIntervalSince1970 }

    public let timestamp: Date
    public let totalW: Double
    public let cpuMW: Double
    public let gpuMW: Double
    public let aneMW: Double
    public let dramMW: Double

    public init(timestamp: Date, totalW: Double, cpuMW: Double = 0,
                gpuMW: Double = 0, aneMW: Double = 0, dramMW: Double = 0) {
        self.timestamp = timestamp
        self.totalW = totalW
        self.cpuMW = cpuMW
        self.gpuMW = gpuMW
        self.aneMW = aneMW
        self.dramMW = dramMW
    }

    public init(_ sample: PowerSample) {
        // On M4 the per-cluster dict is empty and `packagePowerMW` holds total CPU.
        var cpu = sample.cpuClusters.values.reduce(0, +)
        if cpu == 0, sample.cpuClusters.isEmpty {
            cpu = sample.packagePowerMW ?? 0
        }
        self.timestamp = sample.timestamp
        self.totalW = sample.totalSoCPowerW
        self.cpuMW = cpu
        self.gpuMW = sample.gpuPowerMW ?? 0
        self.aneMW = sample.anePowerMW ?? 0
        self.dramMW = sample.dramPowerMW ?? 0
    }
}

/// Pure aggregation over time-sorted sample points. No I/O, no allocation churn.
public enum EnergyCalculator {

    /// Index of the first element with `timestamp >= date`, via binary search.
    ///
    /// Replaces `filter { $0.timestamp >= cutoff }`, which scans the whole
    /// buffer on every call. The buffer is always sorted by timestamp.
    public static func startIndex(of points: [SamplePoint], onOrAfter date: Date) -> Int {
        var low = 0
        var high = points.count
        while low < high {
            let mid = (low + high) / 2
            if points[mid].timestamp < date { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// Time-sorted slice of `points` covering `[from, to]`.
    public static func window(_ points: [SamplePoint], from: Date, to: Date) -> ArraySlice<SamplePoint> {
        let lo = startIndex(of: points, onOrAfter: from)
        var hi = points.count
        while hi > lo, points[hi - 1].timestamp > to { hi -= 1 }
        return points[lo..<hi]
    }

    /// Average / peak / min power plus trapezoidal energy integral.
    ///
    /// Returns `nil` when fewer than two samples cover the period — there is no
    /// interval to integrate over. Callers show a "collecting" placeholder then.
    public static func summary(of points: ArraySlice<SamplePoint>,
                               periodStart: Date, periodEnd: Date,
                               psuEfficiency: Double) -> EnergySummary? {
        guard points.count >= 2, psuEfficiency > 0 else { return nil }

        var sum = 0.0
        var peakW = -Double.infinity
        var troughW = Double.infinity
        var cpu = 0.0, gpu = 0.0, ane = 0.0, dram = 0.0

        for p in points {
            sum += p.totalW
            if p.totalW > peakW { peakW = p.totalW }
            if p.totalW < troughW { troughW = p.totalW }
            cpu += p.cpuMW; gpu += p.gpuMW; ane += p.aneMW; dram += p.dramMW
        }

        let n = Double(points.count)
        let avgPowerW = sum / n

        // Energy = integral of power over time. Gaps between samples (sleep,
        // daemon stopped) are integrated at zero rather than bridged, so a
        // machine that was asleep for a day does not get billed for it.
        var energyJoules = 0.0
        var previous = points.first!
        for current in points.dropFirst() {
            let dt = current.timestamp.timeIntervalSince(previous.timestamp)
            guard dt > 0 else { previous = current; continue }
            energyJoules += (previous.totalW + current.totalW) * 0.5 * min(dt, maxGapSeconds)
            previous = current
        }
        let energyWh = energyJoules / 3600.0

        var componentEnergy: [String: Double] = [:]
        let totalMW = cpu + gpu + ane + dram
        if totalMW > 0 {
            if cpu > 0 { componentEnergy["CPU"] = energyWh * (cpu / totalMW) }
            if gpu > 0 { componentEnergy["GPU"] = energyWh * (gpu / totalMW) }
            if ane > 0 { componentEnergy["ANE"] = energyWh * (ane / totalMW) }
            if dram > 0 { componentEnergy["DRAM"] = energyWh * (dram / totalMW) }
        }

        return EnergySummary(
            periodStart: periodStart, periodEnd: periodEnd, sampleCount: points.count,
            avgPowerW: avgPowerW, peakPowerW: max(peakW, 0), minPowerW: max(troughW, 0),
            energyWh: energyWh,
            estimatedWallEnergyWh: energyWh / psuEfficiency,
            componentEnergyWh: componentEnergy
        )
    }

    /// Longest gap bridged when integrating, in seconds. Beyond this the machine
    /// is presumed asleep and contributes zero energy.
    public static let maxGapSeconds: TimeInterval = 120

    /// Downsample to fixed-width buckets, averaging within each.
    ///
    /// Buckets are anchored at `interval` so they align across refreshes and the
    /// resulting chart stays visually stable instead of shifting every tick.
    public static func bucketed(_ points: ArraySlice<SamplePoint>,
                                bucketSeconds: TimeInterval) -> [SamplePoint] {
        guard bucketSeconds > 0, !points.isEmpty else { return Array(points) }

        let anchor = interval
        var counts: [Int: Int] = [:]
        var totals: [Int: Double] = [:]
        var cpu: [Int: Double] = [:]
        var gpu: [Int: Double] = [:]
        var ane: [Int: Double] = [:]
        var dram: [Int: Double] = [:]

        for p in points {
            let idx = Int((p.timestamp.timeIntervalSince(anchor) / bucketSeconds).rounded(.down))
            counts[idx, default: 0] += 1
            totals[idx, default: 0] += p.totalW
            cpu[idx, default: 0] += p.cpuMW
            gpu[idx, default: 0] += p.gpuMW
            ane[idx, default: 0] += p.aneMW
            dram[idx, default: 0] += p.dramMW
        }

        var out: [SamplePoint] = []
        out.reserveCapacity(counts.count)
        for idx in counts.keys.sorted() {
            let c = Double(counts[idx]!)
            out.append(SamplePoint(
                timestamp: anchor.addingTimeInterval(Double(idx) * bucketSeconds),
                totalW: totals[idx]! / c,
                cpuMW: cpu[idx]! / c, gpuMW: gpu[idx]! / c,
                aneMW: ane[idx]! / c, dramMW: dram[idx]! / c
            ))
        }
        return out
    }

    /// Bucket width for the chart, chosen so a range renders ~30-170 marks.
    /// Drawing 47k `LineMark`s is what makes the Detail tab grind to a halt.
    public static func bucketSeconds(for rangeSeconds: TimeInterval) -> TimeInterval {
        switch rangeSeconds {
        case ..<3601:      return 30       // 1h  → 120 points
        case ..<86401:     return 600      // 24h → 144 points
        case ..<604801:    return 3600     // 7d  → 168 points
        default:           return 86400    // 30d → 30 points
        }
    }

    /// Reference time anchoring buckets to whole intervals.
    public static let interval: Date = Date(timeIntervalSince1970: 0)
}
