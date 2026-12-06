import Foundation
import IOKit

/// The state of the battery, from the battery's own chip ("AppleSmartBattery" in the I/O Registry). Intel and Apple
/// silicon Macs have it. A Mac without a battery has none.
public struct BatteryReading: Equatable, Sendable {
    public let percent: Int
    /// Energy left in the battery.
    public let wattHours: Double
    /// True while the power adapter is not connected.
    public let onBattery: Bool
    public let charging: Bool
    /// macOS's own estimate of the time left on battery, in minutes. Nil while on the power adapter.
    public let macOSMinutesLeft: Int?

    public init(percent: Int, wattHours: Double, onBattery: Bool, charging: Bool, macOSMinutesLeft: Int?) {
        self.percent = percent
        self.wattHours = wattHours
        self.onBattery = onBattery
        self.charging = charging
        self.macOSMinutesLeft = macOSMinutesLeft
    }

    /// How many hours the battery lasts at `watts`. Nil below 0.1 W.
    public func hours(at watts: Double) -> Double? {
        watts >= 0.1 ? wattHours / watts : nil
    }
}

public enum BatteryMeter {
    public static func read() -> BatteryReading? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return nil }
        return reading(dict)
    }

    /// Reads the properties of "AppleSmartBattery". On Apple silicon "CurrentCapacity" is in percent and
    /// "AppleRawCurrentCapacity" in mAh. Older Intel Macs have only mAh in "CurrentCapacity" and "MaxCapacity".
    static func reading(_ p: [String: Any]) -> BatteryReading? {
        func int(_ key: String) -> Int? { (p[key] as? NSNumber)?.intValue }
        guard let current = int("CurrentCapacity"), let max = int("MaxCapacity"), max > 0,
              let mV = int("Voltage"), mV > 0 else { return nil }
        let mAh = int("AppleRawCurrentCapacity") ?? (max > 100 ? current : nil)
        guard let mAh else { return nil }
        let percent = max == 100 ? current : Int((Double(current) / Double(max) * 100).rounded())
        let onBattery = !((p["ExternalConnected"] as? Bool) ?? false)
        // 65535 means that macOS has no estimate yet.
        let minutes = onBattery ? int("AvgTimeToEmpty").flatMap { $0 > 0 && $0 < 65535 ? $0 : nil } : nil
        return BatteryReading(percent: Swift.min(100, Swift.max(0, percent)), wattHours: Double(mAh) * Double(mV) / 1e6,
                              onBattery: onBattery, charging: (p["IsCharging"] as? Bool) ?? false, macOSMinutesLeft: minutes)
    }
}
