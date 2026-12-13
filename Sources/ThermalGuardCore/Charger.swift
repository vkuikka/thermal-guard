import Foundation
import IOKit.ps

/// The charger that powers the Mac: a power adapter, a power bank or a display.
public struct ChargerReading: Equatable, Sendable {
    /// The power that the charger offers, from macOS. A power bank on an i5-1038NG7 offered 20 W at 12 V and 1.67 A.
    public let ratedWatts: Int
    /// The name that the charger reports, for example "96W USB-C Power Adapter". Nil when it reports none.
    public var name: String? = nil
    public let volts: Double?
    public let amps: Double?
    /// The power that comes in from the charger, on average since the reading before (SMC key "PDTR"). Nil on a Mac
    /// without the key.
    public let inWatts: Double?
    /// The power that the battery gives, on average (SMC key "PPBR"). Nil on a Mac without the key.
    public let batteryOutWatts: Double?

    public init(ratedWatts: Int, volts: Double?, amps: Double?, inWatts: Double?, batteryOutWatts: Double? = nil) {
        self.ratedWatts = ratedWatts
        self.volts = volts
        self.amps = amps
        self.inWatts = inWatts
        self.batteryOutWatts = batteryOutWatts
    }

    public enum BatteryFlow: Equatable, Sendable {
        case charging(Double)
        case giving(Double)
        case idle
    }

    /// Where the battery's power goes. The battery's own reading tells when it gives power: while the Mac uses
    /// more than the charger gives. While macOS says that the battery charges, the power into it is the power in minus
    /// the total. Below 0.5 W both are noise: "PPBR" read 0.6 to 0.7 W while the battery was held at 80% with 0 A, and
    /// single readings of "PDTR" and "PSTR" differed by up to 10 W under a changing load.
    public func batteryFlow(total: Double, charging: Bool) -> BatteryFlow {
        if let out = batteryOutWatts, out >= 1 { return .giving(out) }
        if charging, let inW = inWatts, inW - total >= 0.5 { return .charging(inW - total) }
        if batteryOutWatts == nil, let inW = inWatts, total - inW >= 1 { return .giving(total - inW) }
        return .idle
    }
}

public enum ChargerMeter {
    /// Nil when no charger is connected. `inWatts` is the average of "PDTR" from `PowerMeter`.
    public static func read(inWatts: Double?, batteryOutWatts: Double? = nil) -> ChargerReading? {
        guard let d = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] else { return nil }
        return reading(d, inWatts: inWatts, batteryOutWatts: batteryOutWatts)
    }

    /// Reads the dictionary of `IOPSCopyExternalPowerAdapterDetails`: "Watts", "AdapterVoltage" in mV and "Current"
    /// in mA. `pmset -g ac` prints the voltage as "Voltage".
    static func reading(_ d: [String: Any], inWatts: Double?, batteryOutWatts: Double? = nil) -> ChargerReading? {
        func int(_ key: String) -> Int? { (d[key] as? NSNumber)?.intValue }
        guard let watts = int(kIOPSPowerAdapterWattsKey), watts > 0 else { return nil }
        let mV = int("AdapterVoltage").flatMap { $0 > 0 ? Double($0) / 1000 : nil }
        let mA = int(kIOPSPowerAdapterCurrentKey).flatMap { $0 > 0 ? Double($0) / 1000 : nil }
        var r = ChargerReading(ratedWatts: watts, volts: mV, amps: mA, inWatts: inWatts, batteryOutWatts: batteryOutWatts)
        r.name = (d["Name"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        return r
    }
}
