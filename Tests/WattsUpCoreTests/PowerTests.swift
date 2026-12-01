import Foundation
import Testing
@testable import WattsUpCore

struct PowerTests {
    @Test func testCPUAndAggregateLabelsAcrossGenerations() {
        let parser = PowerParser()
        let m1 = parser.parse("""
        CPU Power: 4.521 W
        E-Cluster Power: 1234 mW
        P-Cluster Power: 2987 mW
        P-Core Power: 2987 mW
        CPU Uncore Power: 300 mW
        GPU Power: 0.89 W
        ANE Power: 150000 uW
        DRAM Power: 320000 µW
        Combined Power (CPU + GPU + ANE): 5561 mW
        Package Power: 5700 mW
        Total Power: 5700 mW
        SoC Power: 5700 mW
        Media Engine Power: 19 mW
        """)
        #expect(m1.cpuClusters.count == 3)
        #expect(m1.resolvedCPUPowerMW == 4521)
        #expect(m1.combinedPowerMW == 5561)
        #expect(m1.resolvedOtherPowerMW == 19)
        #expect(abs(m1.totalSoCPowerMW - (5900)) < 1e-8)
        #expect(abs(SamplePoint(m1).totalW - (m1.totalSoCPowerW)) < 1e-8)

        let clustered = parser.parse("""
        E0-Cluster Power: 120 mW
        P1-Cluster Power: 1810 mW
        E-Core Power: 120 mW
        P-Core Power: 1810 mW
        Uncore Power: 70 mW
        """)
        #expect(clustered.resolvedCPUPowerMW == 1930)
        #expect(clustered.totalSoCPowerMW == 2000)

        let m4 = parser.parse("""
        CPU Power: 1.8 W
        GPU Power: 700 mW
        ANE Power: 30 mW
        Combined Power: 2530 mW
        """)
        #expect(m4.cpuClusters.isEmpty)
        #expect(abs(SamplePoint(m4).watts.cpu - (1.8)) < 1e-8)
        #expect(abs(m4.totalSoCPowerW - (2.53)) < 1e-8)
    }

    @Test func testPropertyListStreamHandlesChunkBoundariesAndInvalidSamples() throws {
        let parser = PowerParser()
        var transport = PowerPropertyListStream()
        let values: [String: Double] = ["cpu_power": 950, "gpu_power": 70, "ane_power": 30,
                                          "dram_power": 50, "combined_power": 1050, "package_power": 1100]
        let xml = try PropertyListSerialization.data(fromPropertyList: ["processor": values], format: .xml, options: 0)
        var tail = Data(xml.dropFirst(xml.count / 2))
        tail.append(0)
        tail.append(xml)
        tail.append(0)
        #expect(transport.receive(Data(xml.prefix(xml.count / 2))).isEmpty)
        let result = transport.receive(tail)
        #expect(result.count == 2)
        let point = try #require(parser.parsePropertyList(result[0]))
        #expect(point.resolvedCPUPowerMW == 950)
        #expect(point.totalSoCPowerMW == 1100)
        let invalid = try PropertyListSerialization.data(fromPropertyList: ["invalid": true, "processor": values],
                                                          format: .xml, options: 0)
        #expect(parser.parsePropertyList(invalid) == nil)
    }

    @Test func testLegacyDecodingAndFractionalTimestamps() throws {
        let older = Data(#"{"timestamp":"2026-01-01T00:00:00Z","cpuClusters":{},"extraPower":{"E-Cluster Power":100,"P0-Cluster Power":200,"Combined Power":300,"SoC Power":300}}"#.utf8)
        let sample = try PowerSample.jsonDecoder.decode(PowerSample.self, from: older)
        #expect(sample.resolvedCPUPowerMW == 300)
        #expect(sample.resolvedOtherPowerMW == 0)
        #expect(sample.combinedPowerMW == nil)
        let date = sample.timestamp.addingTimeInterval(0.321)
        let data = try PowerSample.jsonEncoder.encode(PowerSample(timestamp: date, cpuClusters: [:], packagePowerMW: 10))
        let decoded = try PowerSample.jsonDecoder.decode(PowerSample.self, from: data)
        #expect(abs(decoded.timestamp.timeIntervalSince(date) - (0)) < 0.0011)
    }

    @Test func testWeightedEnergyRejectsSleepAndKeepsDomainTotals() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func sample(_ seconds: Double, cpu: Double, gpu: Double, other: Double = 0) -> SamplePoint {
            SamplePoint(timestamp: start.addingTimeInterval(seconds), watts: DomainPower(cpu: cpu, gpu: gpu, other: other))
        }
        let samples = [sample(0, cpu: 2, gpu: 0), sample(5, cpu: 4, gpu: 2),
                       sample(20, cpu: 0, gpu: 4, other: 2), sample(28_800, cpu: 25, gpu: 0)]
        let stats = EnergyCalculator.aggregate(samples[...])
        #expect(stats.sampleCount == 4)
        #expect(stats.gapCount == 1)
        #expect(stats.activeSeconds == 20)
        #expect(abs(stats.energy.cpu - (45 / 3600.0)) < 1e-10)
        #expect(abs(stats.energy.gpu - (50 / 3600.0)) < 1e-10)
        #expect(abs(stats.energy.other - (15 / 3600.0)) < 1e-10)
        #expect(abs(stats.averageW - (5.5)) < 1e-10)
        #expect(stats.minW == 2)
        #expect(stats.maxW == 25)
        let wall = WallPowerModel(baselineW: 3.5, efficiency: 0.88)
        #expect(abs(wall.energy(stats.energyWh, activeSeconds: stats.activeSeconds) - (180 / 3600.0 / 0.88)) < 1e-10)
        #expect(abs(wall.power(0.627) - (4.68977)) < 0.0001)
        #expect(EnergyCalculator.fresh(start, now: start.addingTimeInterval(30)))
        #expect(!EnergyCalculator.fresh(start, now: start.addingTimeInterval(30.01)))
    }
}
