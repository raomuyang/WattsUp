import Foundation

/// Parses the power domains emitted by Apple Silicon's cpu_power sampler.
public struct PowerParser {
    private static let line = try! NSRegularExpression(
        pattern: #"(?im)^\h*([^\r\n:]+?)\h*:\h*([0-9]+(?:\.[0-9]+)?)\h*(mW|uW|µW|μW|W)\b"#
    )
    private static let cluster = try! NSRegularExpression(
        pattern: #"(?i)^(?:[epms]\d*[\s-]*(?:cluster|core)|cpu[\s-]+(?:performance|efficiency))"#
    )

    public init() {}

    static func isCPUCluster(_ label: String) -> Bool {
        cluster.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) != nil
    }

    static func cpuBreakdown(_ readings: [String: Double]) -> Double {
        // An aggregate group supersedes its numbered clusters or individual cores.
        let families = Dictionary(grouping: readings) { reading -> Character in
            let key = reading.key.lowercased()
            if key.hasPrefix("cpu") { return key.contains("efficiency") ? "e" : "p" }
            return key.first ?? "?"
        }
        return families.values.reduce(0) { result, family in
            let clusters = family.filter { $0.key.localizedCaseInsensitiveContains("cluster") || $0.key.lowercased().hasPrefix("cpu") }
            let aggregate = clusters.sorted { $0.key < $1.key }.first {
                $0.key.lowercased().hasPrefix("cpu") || $0.key.dropFirst().first?.isNumber == false
            }
            return result + (aggregate?.value ?? (clusters.isEmpty ? family : clusters).reduce(0) { $0 + $1.value })
        }
    }

    static func isIndependent(_ label: String, hasCPUTotal: Bool) -> Bool {
        let key = label.lowercased()
        if ["combined", "package", "total", "soc power", "system power", "cpu power"].contains(where: key.hasPrefix) {
            return false
        }
        if hasCPUTotal && (key.contains("uncore") || key.hasPrefix("l2 power")) { return false }
        return !isCPUCluster(label)
    }

    public func parse(_ text: String, timestamp: Date = Date()) -> PowerSample {
        var sample = PowerSample(timestamp: timestamp, cpuClusters: [:])
        for match in Self.line.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let label = String(text[Range(match.range(at: 1), in: text)!])
            let unit = text[Range(match.range(at: 3), in: text)!].lowercased()
            guard let value = Double(text[Range(match.range(at: 2), in: text)!]), value.isFinite else { continue }
            let mw = value * (unit == "w" ? 1000 : unit == "mw" ? 1 : 0.001)
            let key = label.lowercased()
            switch key {
            case "cpu power": sample.packagePowerMW = mw
            case "gpu power": sample.gpuPowerMW = mw
            case "ane power", "neural engine power": sample.anePowerMW = mw
            case "dram power", "memory power": sample.dramPowerMW = mw
            case _ where key.hasPrefix("combined power"): sample.combinedPowerMW = mw
            case _ where Self.isCPUCluster(label): sample.cpuClusters[label] = mw
            case _ where key.contains("power") && Self.isIndependent(label, hasCPUTotal: false):
                sample.extraPower[label] = mw
            default: break
            }
        }
        return sample
    }
}

extension PowerParser {
    /// The machine-readable sampler uses milliwatts for processor power fields.
    public func parsePropertyList(_ data: Data, timestamp: Date = Date()) -> PowerSample? {
        guard let root = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let processor = root["processor"] as? [String: Any],
              root["invalid"] as? Bool != true, processor["invalid"] as? Bool != true else { return nil }
        func number(_ value: Any?) -> Double? {
            guard let number = value as? NSNumber, number.doubleValue.isFinite, number.doubleValue >= 0
            else { return nil }
            return number.doubleValue
        }
        let cpu = number(processor["cpu_power"])
        let gpu = number(processor["gpu_power"])
        let ane = number(processor["ane_power"])
        let dram = number(processor["dram_power"] ?? processor["memory_power"])
        let combined = number(processor["combined_power"])
        var clusters: [String: Double] = [:]
        for cluster in processor["clusters"] as? [[String: Any]] ?? [] {
            guard let name = cluster["name"] as? String, Self.isCPUCluster(name),
                  let power = number(cluster["power"] ?? cluster["cluster_power"]) else { continue }
            clusters[name] = power
        }
        guard cpu != nil || (!clusters.isEmpty) || gpu != nil || ane != nil || dram != nil else { return nil }
        var other: [String: Double] = [:]
        // Include only independent rails known to be separate from CPU/GPU/ANE.
        for (key, label) in [("media_power", "Media Engine Power"), ("uncore_power", "Uncore Power")] {
            if Self.isIndependent(label, hasCPUTotal: cpu != nil), let value = number(processor[key]) {
                other[label] = value
            }
        }
        let reportedTime = root["timestamp"] as? Date
        let sampleTime = reportedTime.flatMap { abs($0.timeIntervalSince(timestamp)) < 10 ? $0 : nil } ?? timestamp
        return PowerSample(timestamp: sampleTime, cpuClusters: clusters,
                           gpuPowerMW: gpu, anePowerMW: ane, dramPowerMW: dram, packagePowerMW: cpu,
                           extraPower: other, combinedPowerMW: combined)
    }

}

/// Frame the NUL-delimited plist transport independently of pipe chunk boundaries.
public struct PowerPropertyListStream {
    private var pending = Data()
    public init() {}

    public mutating func receive(_ bytes: Data) -> [Data] {
        pending.append(bytes)
        var frames: [Data] = []
        while let delimiter = pending.firstIndex(of: 0) {
            if delimiter > pending.startIndex {
                frames.append(Data(pending.prefix(upTo: delimiter)))
            }
            pending.removeSubrange(...delimiter)
        }
        if pending.count > 512 * 1024 { pending.removeAll() }
        return frames
    }
}
