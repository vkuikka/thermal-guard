import Foundation
import SMC
import CPUSpeed

public struct Sensor: Identifiable, Equatable, Sendable {
    public let key: String
    public let name: String
    public let celsius: Double
    public var id: String { key }

    public init(key: String, name: String, celsius: Double) {
        self.key = key
        self.name = name
        self.celsius = celsius
    }
}

public struct Fan: Identifiable, Equatable, Sendable {
    public let index: Int
    public let rpm: Double
    public let targetRPM: Double
    public let minRPM: Double
    public let maxRPM: Double
    public let isManual: Bool
    public var id: Int { index }

    public init(index: Int, rpm: Double, targetRPM: Double, minRPM: Double, maxRPM: Double, isManual: Bool) {
        self.index = index
        self.rpm = rpm
        self.targetRPM = targetRPM
        self.minRPM = minRPM
        self.maxRPM = maxRPM
        self.isManual = isManual
    }
}

public enum FanSide: Equatable { case left, center, right }

extension Fan {
    /// Where the fan is in the Mac, seen from above. The SMC does not say this. On Intel MacBook Pros with
    /// two fans, fan 0 is the left one. With one fan it is drawn in the middle.
    public static func side(index: Int, count: Int) -> FanSide {
        if count <= 1 { return .center }
        if index == 0 { return .left }
        if index == count - 1 { return .right }
        return .center
    }

    /// "Left fan", "Right fan", or "Fan 2" for a fan between them or the only fan.
    public static func name(index: Int, count: Int) -> String {
        switch side(index: index, count: count) {
        case .left: "Left fan"
        case .right: "Right fan"
        case .center: "Fan \(index + 1)"
        }
    }
}

public enum FanMode: String, CaseIterable, Identifiable {
    case auto = "Auto", curve = "Curve", fixed = "Fixed", max = "Max"
    public var id: String { rawValue }
}

public struct Snapshot: Equatable, Sendable {
    public let date: Date
    public let cpuCelsius: Double?
    public let sensors: [Sensor]
    public let fans: [Fan]
    public let pressure: ThermalPressure
    /// Clock speed in GHz that one core reaches now.
    public let cpuGHz: Double?
    /// Speed limit that macOS sets, in percent. 100 means no limit.
    public let macOSSpeedLimit: Int?

    public init(date: Date, cpuCelsius: Double?, sensors: [Sensor], fans: [Fan], pressure: ThermalPressure,
                cpuGHz: Double?, macOSSpeedLimit: Int?) {
        self.date = date
        self.cpuCelsius = cpuCelsius
        self.sensors = sensors
        self.fans = fans
        self.pressure = pressure
        self.cpuGHz = cpuGHz
        self.macOSSpeedLimit = macOSSpeedLimit
    }
}

public enum CPUSpeed {
    /// Top turbo speed in GHz, from the kernel. It is 3.8 on an i5-1038NG7.
    public static let maxGHz: Double? = {
        var ratio: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("machdep.xcpm.hard_plimit_max_100mhz_ratio", &ratio, &size, nil, 0) == 0, ratio > 0 else { return nil }
        return Double(ratio) / 10
    }()

    public static func measureGHz() -> Double? {
        // The scheduler puts a high-priority thread on a core that runs at full speed.
        var ghz = 0.0
        DispatchQueue.global(qos: .userInteractive).sync { ghz = cpu_measure_ghz() }
        return ghz > 0 ? ghz : nil
    }

    public static func macOSLimit() -> Int? {
        let l = cpu_macos_speed_limit()
        return l >= 0 ? Int(l) : nil
    }
}

/// SMC temperature keys with known meaning on Intel MacBook Pros. Order is display order.
public let knownSensors: [(key: String, name: String)] = [
    ("TCXC", "CPU die"),
    ("TC1C", "CPU core 1"), ("TC2C", "CPU core 2"), ("TC3C", "CPU core 3"), ("TC4C", "CPU core 4"),
    ("TC0P", "CPU proximity"),
    ("TCGC", "GPU"),
    ("TCSA", "CPU system agent"),
    ("TM0P", "Memory"),
    ("TPCD", "Platform controller hub"),
    ("TH0a", "SSD"),
    ("TB0T", "Battery"),
    ("TW0P", "Wi-Fi"),
    ("Ts0P", "Palm rest"),
    ("TA0V", "Ambient"),
]

public enum SMCReader {
    public static func double(_ key: String) -> Double? {
        var v = SMCValue()
        guard smc_read(key, &v) == 0 else { return nil }
        var d = 0.0
        return smc_value_to_double(&v, &d) ? d : nil
    }

    /// Encodes a value with the same type the key already has.
    public static func encode(_ value: Double, forKey key: String) -> [UInt8]? {
        var v = SMCValue()
        guard smc_read(key, &v) == 0 else { return nil }
        let type = withUnsafeBytes(of: v.type) { String(decoding: $0.prefix(4), as: UTF8.self) }
        switch type {
        case "flt ": return withUnsafeBytes(of: Float(value)) { Array($0) }  // little-endian
        case "fpe2": let n = UInt16(max(0, value * 4)); return [UInt8(n >> 8), UInt8(n & 0xff)]
        case "ui8 ": return [UInt8(max(0, min(255, value)))]
        default: return nil
        }
    }

    public static func write(_ value: Double, toKey key: String) -> Bool {
        guard let bytes = encode(value, forKey: key) else { return false }
        return smc_write(key, bytes, UInt32(bytes.count)) == 0
    }

    public static func fanCount() -> Int { Int(double("FNum") ?? 0) }

    /// Fan count and each fan's min and max speed do not change. The code reads them once.
    private static let fanLimits: [(min: Double, max: Double)] = (0..<fanCount()).map { i in
        (double("F\(i)Mn") ?? 0, double("F\(i)Mx") ?? 0)
    }

    public static func fans() -> [Fan] {
        fanLimits.indices.compactMap { i in
            guard let rpm = double("F\(i)Ac") else { return nil }
            return Fan(index: i, rpm: rpm,
                       targetRPM: double("F\(i)Tg") ?? 0,
                       minRPM: fanLimits[i].min,
                       maxRPM: fanLimits[i].max,
                       isManual: (double("F\(i)Md") ?? 0) == 1)
        }
    }

    public static func sensors() -> [Sensor] {
        knownSensors.compactMap { s in
            guard let c = double(s.key), c > 0, c < 130 else { return nil }
            return Sensor(key: s.key, name: s.name, celsius: c)
        }
    }

    /// With `allSensors` false, only the CPU die sensor is read. The alerts need only that one.
    /// With `measureSpeed` false, `cpuGHz` is nil. With `fans` given, the fans are not read and the
    /// snapshot uses those.
    public static func snapshot(now: Date = Date(), allSensors: Bool = true, measureSpeed: Bool = true,
                                fans knownFans: [Fan]? = nil) -> Snapshot {
        var sensors: [Sensor] = []
        if !allSensors, let c = double("TCXC"), c > 0, c < 130 {
            sensors = [Sensor(key: "TCXC", name: "CPU die", celsius: c)]
        } else {
            sensors = self.sensors()
        }
        let cpu = sensors.first { $0.key == "TCXC" }?.celsius
            ?? sensors.filter { $0.key.hasPrefix("TC") && $0.key.hasSuffix("C") }.map(\.celsius).max()
            ?? sensors.first { $0.key == "TC0P" }?.celsius
        return Snapshot(date: now, cpuCelsius: cpu, sensors: sensors, fans: knownFans ?? fans(), pressure: .current(),
                        cpuGHz: measureSpeed ? CPUSpeed.measureGHz() : nil, macOSSpeedLimit: CPUSpeed.macOSLimit())
    }
}
