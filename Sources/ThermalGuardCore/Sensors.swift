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
    /// Top turbo speed in GHz, from the kernel. It is 3.8 on an i5-1038NG7. Nil on Apple silicon.
    public static let maxGHz: Double? = {
        var ratio: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("machdep.xcpm.hard_plimit_max_100mhz_ratio", &ratio, &size, nil, 0) == 0, ratio > 0 else { return nil }
        return Double(ratio) / 10
    }()

    /// False on Apple silicon. On an M2 Pro in Low Power Mode, a core needs about 50 ms to reach its top speed,
    /// and the 8 ms loop read from 1.4 to 2.7 GHz while the top speed was 2.7 GHz. A loop that is long enough would
    /// use several percent of a core.
    public static let canMeasure = !SMCReader.isAppleSilicon

    public static func measureGHz() -> Double? {
        guard canMeasure else { return nil }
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
/// On Apple silicon the SMC has the keys of the SSD, the battery, Wi-Fi and the palm rest too.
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

/// On Apple silicon the SMC has many sensors for each part, and the keys differ between chips. The app shows the
/// hottest sensor of each group as one sensor. On an M2 Pro, the keys that start with "Tp" are on the performance
/// cores, "Te" on the efficiency cores and "Tg" on the GPU.
public let sensorGroups: [(key: String, name: String, prefixes: [String])] = [
    ("CPU", "CPU, hottest core", ["Tp", "Te"]),
    ("GPU", "GPU", ["Tg"]),
]

public enum SMCReader {
    /// True on a Mac with Apple silicon, also when the app runs under Rosetta.
    public static let isAppleSilicon: Bool = {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }()

    /// The key of the sensor that the app uses as the CPU temperature: the CPU die on Intel and the hottest
    /// core on Apple silicon.
    public static let cpuKey = isAppleSilicon ? "CPU" : "TCXC"

    public static func double(_ key: String) -> Double? {
        var v = SMCValue()
        guard smc_read(key, &v) == 0 else { return nil }
        var d = 0.0
        return smc_value_to_double(&v, &d) ? d : nil
    }

    /// The four-character type of a key, for example "flt " or "ui8 ".
    private static func type(_ key: String) -> String? {
        var v = SMCValue()
        guard smc_read(key, &v) == 0 else { return nil }
        return withUnsafeBytes(of: v.type) { String(decoding: $0.prefix(4), as: UTF8.self) }
    }

    /// Encodes a value with the same type the key already has.
    public static func encode(_ value: Double, forKey key: String) -> [UInt8]? {
        switch type(key) {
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

    /// The float keys of each sensor group, on Apple silicon only. The SMC of an M2 Pro has about 2200 keys.
    /// Listing them takes about 0.4 s, so the app does it once.
    private static let groupKeys: [String: [String]] = {
        guard isAppleSilicon else { return [:] }
        let all = (0..<smc_key_count()).compactMap { i -> String? in
            var name = [CChar](repeating: 0, count: 5)
            guard smc_key_at(i, &name) == 0 else { return nil }
            return String(decoding: name.prefix(4).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return Dictionary(uniqueKeysWithValues: sensorGroups.map { g in
            (g.key, all.filter { key in g.prefixes.contains { key.hasPrefix($0) } && type(key) == "flt " })
        })
    }()

    /// A core that is not in use can give a value that is not a temperature. On an M2 Pro these values are
    /// below 10 °C. So only readings from 15 °C count.
    static func hottest(_ readings: [Double]) -> Double? {
        readings.filter { $0 >= 15 && $0 < 130 }.max()
    }

    private static func groupSensor(_ key: String) -> Sensor? {
        guard let group = sensorGroups.first(where: { $0.key == key }),
              let c = hottest((groupKeys[key] ?? []).compactMap(double)) else { return nil }
        return Sensor(key: key, name: group.name, celsius: c)
    }

    private static func cpuSensor() -> Sensor? {
        if isAppleSilicon { return groupSensor(cpuKey) }
        guard let c = double("TCXC"), c > 0, c < 130 else { return nil }
        return Sensor(key: "TCXC", name: "CPU die", celsius: c)
    }

    public static func sensors() -> [Sensor] {
        sensorGroups.compactMap { groupSensor($0.key) } + knownSensors.compactMap { s in
            guard let c = double(s.key), c > 0, c < 130 else { return nil }
            return Sensor(key: s.key, name: s.name, celsius: c)
        }
    }

    /// With `allSensors` false, only the CPU sensor is read. The alerts need only that one.
    /// With `measureSpeed` false, `cpuGHz` is nil. With `fans` given, the fans are not read and the
    /// snapshot uses those.
    public static func snapshot(now: Date = Date(), allSensors: Bool = true, measureSpeed: Bool = true,
                                fans knownFans: [Fan]? = nil) -> Snapshot {
        var sensors: [Sensor] = []
        if !allSensors, let s = cpuSensor() {
            sensors = [s]
        } else {
            sensors = self.sensors()
        }
        let cpu = sensors.first { $0.key == cpuKey }?.celsius
            ?? sensors.filter { $0.key.hasPrefix("TC") && $0.key.hasSuffix("C") }.map(\.celsius).max()
            ?? sensors.first { $0.key == "TC0P" }?.celsius
        return Snapshot(date: now, cpuCelsius: cpu, sensors: sensors, fans: knownFans ?? fans(), pressure: .current(),
                        cpuGHz: measureSpeed ? CPUSpeed.measureGHz() : nil, macOSSpeedLimit: CPUSpeed.macOSLimit())
    }
}
