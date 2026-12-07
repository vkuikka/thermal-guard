import Foundation
import IOKit
import IOKit.ps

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
        return reading(dict, shown: shownByMacOS())
    }

    /// The percent and the time left that macOS shows, for example in the menu bar and with `pmset -g batt`.
    /// On a 2020 Intel MacBook Pro the battery's own chip said 94% (3743 of 3980 mAh) while macOS showed 99%. On an
    /// M2 Pro the battery's chip estimated 624 minutes left (`AvgTimeToEmpty`, an average of about one minute) while
    /// macOS estimated 1104.
    static func shownByMacOS() -> (percent: Int, minutesLeft: Int?)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let percent = d[kIOPSCurrentCapacityKey] as? Int else { continue }
            // -1 means that macOS has no estimate yet.
            let minutes = (d[kIOPSTimeToEmptyKey] as? Int).flatMap { $0 > 0 ? $0 : nil }
            return (percent, minutes)
        }
        return nil
    }

    /// Reads the properties of "AppleSmartBattery". On Apple silicon "CurrentCapacity" is in percent and
    /// "AppleRawCurrentCapacity" in mAh. Older Intel Macs have only mAh in "CurrentCapacity" and "MaxCapacity".
    /// `shown` is the percent and the time left that macOS shows. Without it both are from the battery's own chip.
    static func reading(_ p: [String: Any], shown: (percent: Int, minutesLeft: Int?)? = nil) -> BatteryReading? {
        func int(_ key: String) -> Int? { (p[key] as? NSNumber)?.intValue }
        guard let current = int("CurrentCapacity"), let max = int("MaxCapacity"), max > 0,
              let mV = int("Voltage"), mV > 0 else { return nil }
        let mAh = int("AppleRawCurrentCapacity") ?? (max > 100 ? current : nil)
        guard let mAh else { return nil }
        let percent = shown?.percent ?? (max == 100 ? current : Int((Double(current) / Double(max) * 100).rounded()))
        let onBattery = !((p["ExternalConnected"] as? Bool) ?? false)
        // 65535 means that the battery's chip has no estimate yet.
        let chipMinutes = int("AvgTimeToEmpty").flatMap { $0 > 0 && $0 < 65535 ? $0 : nil }
        let minutes = onBattery ? (shown.map { $0.minutesLeft } ?? chipMinutes) : nil
        return BatteryReading(percent: Swift.min(100, Swift.max(0, percent)), wattHours: Double(mAh) * Double(mV) / 1e6,
                              onBattery: onBattery, charging: (p["IsCharging"] as? Bool) ?? false, macOSMinutesLeft: minutes)
    }
}
