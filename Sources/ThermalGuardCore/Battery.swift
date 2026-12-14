import Foundation
import IOKit
import IOKit.ps

/// The state of the battery, from the battery's own chip ("AppleSmartBattery" in the I/O Registry). Intel and Apple
/// silicon Macs have it. A Mac without a battery has none.
public struct BatteryReading: Equatable, Sendable {
    /// The percent that macOS shows.
    public let percent: Int
    /// The percent of the battery's own chip ("StateOfCharge"). The SMC's charge limit compares with this one. It is
    /// lower than the percent that macOS shows: 91% when macOS showed 95%.
    public let chipPercent: Int
    /// The percent that macOS shows divided by the chip's percent from mAh, for example 95 / 90.3 = 1.05. Nil when
    /// macOS shows 100% or below 10%, where the ratio is not exact, or when the values are missing.
    public let macOSScale: Double?
    /// Energy left in the battery.
    public let wattHours: Double
    /// True while the power adapter is not connected.
    public let onBattery: Bool
    public let charging: Bool
    /// macOS's own estimate of the time left on battery, in minutes. Nil while on the power adapter.
    public let macOSMinutesLeft: Int?

    public init(percent: Int, chipPercent: Int? = nil, macOSScale: Double? = nil, wattHours: Double, onBattery: Bool,
                charging: Bool, macOSMinutesLeft: Int?) {
        self.percent = percent
        self.chipPercent = chipPercent ?? percent
        self.macOSScale = macOSScale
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
        let rawMax = int("AppleRawMaxCapacity") ?? (max > 100 ? max : nil)
        let exact = rawMax.flatMap { $0 > 0 ? Double(mAh) / Double($0) * 100 : nil }
        let chipPercent = ((p["BatteryData"] as? [String: Any])?["StateOfCharge"] as? NSNumber)?.intValue
            ?? (max == 100 ? current : exact.map { Int($0.rounded()) } ?? current)
        let percent = shown?.percent ?? chipPercent
        var scale: Double?
        if let shown = shown?.percent, (10...99).contains(shown), let exact, exact >= 10 { scale = Double(shown) / exact }
        let onBattery = !((p["ExternalConnected"] as? Bool) ?? false)
        // 65535 means that the battery's chip has no estimate yet.
        let chipMinutes = int("AvgTimeToEmpty").flatMap { $0 > 0 && $0 < 65535 ? $0 : nil }
        let minutes = onBattery ? (shown.map { $0.minutesLeft } ?? chipMinutes) : nil
        return BatteryReading(percent: Swift.min(100, Swift.max(0, percent)),
                              chipPercent: Swift.min(100, Swift.max(0, chipPercent)), macOSScale: scale, wattHours: Double(mAh) * Double(mV) / 1e6,
                              onBattery: onBattery, charging: (p["IsCharging"] as? Bool) ?? false, macOSMinutesLeft: minutes)
    }
}

/// A limit that macOS sets on charging, for example Optimized Battery Charging holding the battery at 80%. macOS
/// (powerd) keeps the limits in /Library/Preferences/com.apple.powerd.charging.plist, which every user can read. The
/// file has "policies", a keyed archive of `ChargeCtrlPolicy` objects with "reason", "soclimit" (percent) and
/// "terminated".
public struct ChargeHold: Equatable, Sendable {
    /// The reason that powerd gives, for example "optimizedBatteryCharging".
    public let reason: String
    public let limitPercent: Int

    /// The reason as words, for example "Optimized battery charging" for "optimizedBatteryCharging".
    public var reasonText: String {
        var words: [String] = []
        for c in reason {
            if c.isUppercase || words.isEmpty { words.append(String(c).lowercased()) } else { words[words.count - 1].append(c) }
        }
        let text = words.joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static let file = URL(fileURLWithPath: "/Library/Preferences/com.apple.powerd.charging.plist")

    public static func read() -> ChargeHold? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return parse(data)
    }

    /// The first limit that has not ended.
    static func parse(_ fileData: Data) -> ChargeHold? {
        guard let top = try? PropertyListSerialization.propertyList(from: fileData, format: nil) as? [String: Any],
              let archive = top["policies"] as? Data,
              let root = try? PropertyListSerialization.propertyList(from: archive, format: nil) as? [String: Any],
              let objects = root["$objects"] as? [Any] else { return nil }
        for case let policy as [String: Any] in objects {
            guard let limit = (policy["soclimit"] as? NSNumber)?.intValue,
                  (policy["terminated"] as? Bool) != true,
                  let index = policy["reason"].flatMap(uidIndex), index < objects.count,
                  let reason = objects[index] as? String else { continue }
            return ChargeHold(reason: reason, limitPercent: limit)
        }
        return nil
    }

    /// The index in "$objects" that a keyed archive reference points to. Foundation has no public type for it, but
    /// its description is "<CFKeyedArchiverUID 0x...>{value = 3}".
    private static func uidIndex(_ uid: Any) -> Int? {
        let text = String(describing: uid)
        guard let r = text.range(of: "value = ") else { return nil }
        return Int(text[r.upperBound...].prefix { $0.isNumber })
    }
}

/// The charge limit of the SMC on Intel Macs: the battery stops charging at this percent (key "BCLM", 100 means no
/// limit). Writing it needs root, so the app sets it through the helper. Apple silicon has no such key.
public enum ChargeLimit {
    public static let key = "BCLM"
    public static let lowest = 50

    /// The limit now, or nil on a Mac without the key.
    public static func read() -> Int? {
        guard !SMCReader.isAppleSilicon, let v = SMCReader.double(key), v > 0 else { return nil }
        return Int(v)
    }

    public static func clamp(_ percent: Int) -> Int { min(100, max(lowest, percent)) }

    /// The SMC value for a limit in the percent that macOS shows. `scale` is `BatteryReading.macOSScale`: the SMC
    /// compares the limit with the chip's percent, which is lower.
    public static func smcValue(forShown limit: Int, scale: Double) -> Int {
        limit >= 100 || scale <= 0 ? 100 : clamp(Int((Double(limit) / scale).rounded()))
    }

    /// The percent that macOS shows for an SMC value.
    public static func shown(smcValue value: Int, scale: Double) -> Int {
        value >= 100 ? 100 : min(100, Int((Double(value) * scale).rounded()))
    }

    /// The limits that the user can choose: whole percents from 50% to 100%.
    public static let choices = Array(lowest...100)

    /// The limit at a point of the battery bar, as a fraction of its width: the choice nearest to that percent.
    public static func atFraction(_ fraction: Double, choices: [Int] = choices) -> Int {
        let percent = fraction * 100
        return choices.min(by: { abs(Double($0) - percent) < abs(Double($1) - percent) }) ?? 100
    }
}
