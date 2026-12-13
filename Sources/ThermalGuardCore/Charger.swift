import Foundation
import IOKit.ps

/// The charger that powers the Mac: a power adapter, a power bank or a display.
public struct ChargerReading: Equatable, Sendable {
    /// The power that the charger offers, from macOS. A power bank on an i5-1038NG7 offered 20 W at 12 V and 1.67 A.
    public let ratedWatts: Int
    public let volts: Double?
    public let amps: Double?
    /// The power that comes in from the charger, on average since the reading before (SMC key "PDTR"). Nil on a Mac
    /// without the key.
    public let inWatts: Double?

    public init(ratedWatts: Int, volts: Double?, amps: Double?, inWatts: Double?) {
        self.ratedWatts = ratedWatts
        self.volts = volts
        self.amps = amps
        self.inWatts = inWatts
    }

    /// The power into the battery: the power in minus the total power of the Mac. Below 0 the battery gives power
    /// although the charger is connected, because the Mac uses more than the charger gives.
    public func batteryWatts(total: Double) -> Double? {
        inWatts.map { $0 - total }
    }
}

public enum ChargerMeter {
    /// Nil when no charger is connected. `inWatts` is the average of "PDTR" from `PowerMeter`.
    public static func read(inWatts: Double?) -> ChargerReading? {
        guard let d = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] else { return nil }
        return reading(d, inWatts: inWatts)
    }

    /// Reads the dictionary of `IOPSCopyExternalPowerAdapterDetails`: "Watts", "AdapterVoltage" in mV and "Current"
    /// in mA. `pmset -g ac` prints the voltage as "Voltage".
    static func reading(_ d: [String: Any], inWatts: Double?) -> ChargerReading? {
        func int(_ key: String) -> Int? { (d[key] as? NSNumber)?.intValue }
        guard let watts = int(kIOPSPowerAdapterWattsKey), watts > 0 else { return nil }
        let mV = int("AdapterVoltage").flatMap { $0 > 0 ? Double($0) / 1000 : nil }
        let mA = int(kIOPSPowerAdapterCurrentKey).flatMap { $0 > 0 ? Double($0) / 1000 : nil }
        return ChargerReading(ratedWatts: watts, volts: mV, amps: mA, inWatts: inWatts)
    }
}
