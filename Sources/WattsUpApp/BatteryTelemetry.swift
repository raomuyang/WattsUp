import Foundation
import IOKit
import IOKit.ps

struct BatteryTelemetry: Equatable, Sendable {
    let onBattery: Bool
    let dischargeW: Double?

    static func read() -> Self? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              list.contains(where: { source in
                  let description = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any]
                  return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
              }) else { return nil }
        let onBattery = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() as String? == kIOPSBatteryPowerValue
        var discharge: Double?
        if onBattery {
            let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if battery != 0 {
                defer { IOObjectRelease(battery) }
                func number(_ key: String) -> NSNumber? {
                    IORegistryEntryCreateCFProperty(battery, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
                }
                if let voltage = number("Voltage")?.doubleValue,
                   let current = number("InstantAmperage")?.int32Value, voltage > 0, current < 0 {
                    discharge = voltage * -Double(current) / 1_000_000
                }
            }
        }
        return Self(onBattery: onBattery, dischargeW: discharge)
    }
}
