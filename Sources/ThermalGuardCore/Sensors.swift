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
    /// Nil when the app did not measure the speed.
    public let speed: SpeedReading?
    /// Clock speed in GHz that one core reaches now. On Apple silicon, the highest speed that a performance core
    /// ran at since the reading before.
    public var cpuGHz: Double? { speed?.ghz }
    /// Power of each part. Empty when the app did not read it.
    public let power: [PowerReading]
    /// Nil on a Mac without a battery, and when the app did not read it.
    public let battery: BatteryReading?
    /// Nil when no charger is connected, and when the app did not read it. The app reads it with the battery.
    public let charger: ChargerReading?
    /// Speed limit that macOS sets, in percent. 100 means no limit.
    public let macOSSpeedLimit: Int?

    /// `old` with the sensors of `new` in place of the ones with the same key. Sensors only in `new` are added at the end.
    public static func merge(_ new: [Sensor], into old: [Sensor]) -> [Sensor] {
        let byKey = Dictionary(new.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let oldKeys = Set(old.map(\.key))
        return old.map { byKey[$0.key] ?? $0 } + new.filter { !oldKeys.contains($0.key) }
    }

    /// The same reading with another list of sensors.
    public func with(sensors: [Sensor]) -> Snapshot {
        Snapshot(date: date, cpuCelsius: cpuCelsius, sensors: sensors, fans: fans, pressure: pressure, speed: speed, power: power,
                 battery: battery, charger: charger, macOSSpeedLimit: macOSSpeedLimit)
    }

    public init(date: Date, cpuCelsius: Double?, sensors: [Sensor], fans: [Fan], pressure: ThermalPressure,
                speed: SpeedReading?, power: [PowerReading] = [], battery: BatteryReading? = nil, charger: ChargerReading? = nil,
                macOSSpeedLimit: Int?) {
        self.date = date
        self.cpuCelsius = cpuCelsius
        self.sensors = sensors
        self.fans = fans
        self.pressure = pressure
        self.speed = speed
        self.power = power
        self.battery = battery
        self.charger = charger
        self.macOSSpeedLimit = macOSSpeedLimit
    }
}

/// One speed reading. On Apple silicon it covers all the time since the reading before.
public struct SpeedReading: Equatable, Sendable {
    public var date: Date
    /// Highest speed of the fastest cores in GHz. On Apple silicon nil if they did not run.
    public var ghz: Double?
    /// Apple silicon only: the highest speed of the efficiency cores in GHz. Nil if they did not run.
    public var efficiencyGHz: Double?
    /// Apple silicon only: how long the fastest cores were busy, added up over the cores. Two cores busy for
    /// one second each count as two seconds.
    public var busySeconds: Double
    /// Apple silicon only: the same for the efficiency cores.
    public var efficiencyBusySeconds: Double

    public init(date: Date, ghz: Double?, efficiencyGHz: Double? = nil, busySeconds: Double = 0,
                efficiencyBusySeconds: Double = 0) {
        self.date = date
        self.ghz = ghz
        self.efficiencyGHz = efficiencyGHz
        self.busySeconds = busySeconds
        self.efficiencyBusySeconds = efficiencyBusySeconds
    }
}

public enum CPUSpeed {
    /// Top speed in GHz. On Intel, the top turbo speed from the kernel: 3.8 on an i5-1038NG7. On Apple silicon, the
    /// top speed step of the fastest cores: 3.504 on an M2 Pro.
    public static let maxGHz: Double? = {
        if SMCReader.isAppleSilicon { return SpeedSteps.ghz?.last }
        var ratio: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("machdep.xcpm.hard_plimit_max_100mhz_ratio", &ratio, &size, nil, 0) == 0, ratio > 0 else { return nil }
        return Double(ratio) / 10
    }()

    /// On Intel the app measures the speed with a short loop. On Apple silicon it reads the speed steps that macOS
    /// counts. The loop does not work there: on an M2 Pro in Low Power Mode, a core needs about 50 ms to reach its top
    /// speed, and the 8 ms loop read from 1.4 to 2.7 GHz while the top speed was 2.7 GHz.
    public static let canMeasure = SMCReader.isAppleSilicon ? SpeedSteps.ghz != nil : true

    /// Apple silicon only: the top speed step of the efficiency cores, 2.424 GHz on an M2 Pro.
    public static let efficiencyMaxGHz: Double? = SpeedSteps.efficiencyGHz?.last

    /// On Intel the app learns the top speed from readings while the CPU is cool. On Apple silicon the chip's table
    /// gives it.
    public static let learnsTopSpeed = !SMCReader.isAppleSilicon

    /// The speed now. On Apple silicon also the speed of the efficiency cores and how long each kind was busy.
    public static func measure(now: Date = Date()) -> SpeedReading? {
        if SMCReader.isAppleSilicon { return SpeedSteps.read(now: now) }
        return measureGHz().map { SpeedReading(date: now, ghz: $0) }
    }

    public static func measureGHz() -> Double? {
        if SMCReader.isAppleSilicon { return SpeedSteps.read(now: Date())?.ghz }
        // The scheduler puts a high-priority thread on a core that runs at full speed.
        var ghz = 0.0
        DispatchQueue.global(qos: .userInteractive).sync { ghz = cpu_measure_ghz() }
        return ghz > 0 ? ghz : nil
    }

    /// The app shows the highest speed of this many seconds.
    public static let window: TimeInterval = 30

    /// The speed that the app shows, from the readings of the last 30 s. It is the highest speed of the kind of cores
    /// that were busy longer: the fastest cores in percent of `maxGHz`, or the efficiency cores in percent of
    /// `efficiencyMaxGHz`. Then `efficiency` is true. At most 100. Nil without a reading in that time.
    public static func shown(_ readings: [SpeedReading], now: Date, maxGHz: Double?, efficiencyMaxGHz: Double?)
        -> (percent: Double?, efficiency: Bool) {
        let recent = readings.filter { now.timeIntervalSince($0.date) <= window }
        let fast = percent(recent.compactMap(\.ghz), of: maxGHz)
        let efficiency = percent(recent.compactMap(\.efficiencyGHz), of: efficiencyMaxGHz)
        let efficiencyBusier = recent.map(\.efficiencyBusySeconds).reduce(0, +) > recent.map(\.busySeconds).reduce(0, +)
        if let efficiency, efficiencyBusier || fast == nil { return (efficiency, true) }
        return (fast, false)
    }

    private static func percent(_ ghz: [Double], of max: Double?) -> Double? {
        guard let max, max > 0, let top = ghz.max() else { return nil }
        return min(100, top / max * 100)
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

/// SMC temperature keys with one sensor each on Apple silicon. Apple does not say what the keys measure. The names
/// are from the tables of Asahi Linux, Stats and iSMC. docs/development.md lists which names were checked.
public let appleSiliconSensors: [(key: String, name: String)] = [
    ("TH0a", "SSD"),
    ("TW0P", "Wi-Fi"),
    ("TB0T", "Battery"),
    ("Ts0P", "Palm rest"),
    ("TaLP", "Airflow left"),
    ("TaRF", "Airflow right"),
    ("TCHP", "Charger"),
    ("TPDX", "Power delivery chips"),
    ("TaLT", "Thunderbolt left"),
    ("TaRT", "Thunderbolt right"),
    ("TAOL", "Ambient"),
]

/// On Apple silicon the SMC has many sensors for each part, and the keys differ between chips. The app shows the
/// hottest sensor of each group as one sensor. `SMCReader.groupKeys` says which keys are in each group.
public let sensorGroups: [(key: String, name: String)] = [
    ("CPU", "CPU, hottest core"),
    ("Pcores", "Performance cores"),
    ("Ecores", "Efficiency cores"),
    ("GPU", "GPU"),
    ("Memory", "Memory"),
    ("Neural", "Neural Engine"),
    ("Heatsink", "Heatsink"),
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

    /// The chip, such as "Apple M2 Pro". Under Rosetta it is "VirtualApple".
    static let chipName: String = {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0) == 0 else { return "" }
        return String(cString: buf)
    }()

    /// All keys of the SMC with their types. The SMC of an M2 Pro has about 2200 keys. Listing them takes about
    /// 0.4 s, so the app does it once, when it first needs them.
    static let allKeys: [(key: String, type: String)] = (0..<smc_key_count()).compactMap { i in
        var name = [CChar](repeating: 0, count: 5)
        guard smc_key_at(i, &name) == 0 else { return nil }
        let key = String(decoding: name.prefix(4).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return type(key).map { (key, $0) }
    }

    /// All temperature keys, on Apple silicon only: 243 on an M2 Pro.
    public static let temperatureKeys: [String] = isAppleSilicon
        ? allKeys.filter { $0.key.hasPrefix("T") && $0.type == "flt " }.map(\.key)
        : []

    /// Reads all temperature keys. On an M2 Pro it takes about 10 ms. Call it from the queue that reads the SMC.
    public static func temperatures() -> [String: Double] {
        Dictionary(temperatureKeys.compactMap { k in double(k).map { (k, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// The keys of each sensor group, on Apple silicon only.
    private static let groupKeys: [String: [String]] = groupKeys(temperatureKeys, chip: chipName)

    private static let foundLock = NSLock()
    private static var found: [String] = []
    /// The Neural Engine keys that the stress test found on this Mac. When there are any, the app uses them instead
    /// of the keys that it knows from the chip name.
    public static var foundNeuralKeys: [String] {
        get { foundLock.withLock { found } }
        set { foundLock.withLock { found = newValue } }
    }

    /// With this on, the app does not use the Neural Engine keys that it knows from the chip name, as on a chip that
    /// no table covers. For testing the "Find sensor" button on an M2.
    nonisolated(unsafe) public static var ignoresChipNeuralKeys = false

    /// The keys of a sensor group on this Mac.
    public static func keys(ofGroup group: String) -> [String] {
        if group == "Neural" {
            let f = foundNeuralKeys
            if !f.isEmpty { return f }
            if ignoresChipNeuralKeys { return [] }
        }
        return groupKeys[group] ?? []
    }

    /// The keys of each sensor group, from the temperature keys of the SMC and the chip name. On M1 to M6, keys that
    /// start with "Tp" are on the fastest cores, "Te" on the efficiency cores, "Tg" on the GPU and "Th0" on the
    /// heatsink. The exceptions are the M1, where two "Tp" keys are on the efficiency cores, and the memory keys,
    /// which only the M1 and the M4 have. On the M5 the "Tm" keys are on cores, not memory.
    static func groupKeys(_ keys: [String], chip: String) -> [String: [String]] {
        let words = chip.split(separator: " ")
        var p = keys.filter { $0.hasPrefix("Tp") }
        var e = keys.filter { $0.hasPrefix("Te") }
        var memory: [String] = []
        // On an M2 Pro, Ta0V and Ta0W read 32 to 45 °C only while the Neural Engine runs, and give "off" values (0
        // and 9.5) at other times. No published table names them. Not checked on the other M2 chips. On other chips
        // the stress test can find the Neural Engine's keys (`NeuralEngineFinder`).
        let neural = words.contains("M2") ? keys.filter(["Ta0V", "Ta0W"].contains) : []
        if words.contains("M1") {
            let m1E = ["Tp09", "Tp0T"]
            e = keys.filter(m1E.contains)
            p.removeAll(where: m1E.contains)
            memory = keys.filter(["Tm02", "Tm06", "Tm08", "Tm09"].contains)
        } else if words.contains("M4") {
            memory = keys.filter(["Tm0p", "Tm1p", "Tm2p"].contains)
        }
        return ["CPU": p + e, "Pcores": p, "Ecores": e, "GPU": keys.filter { $0.hasPrefix("Tg") },
                "Memory": memory, "Neural": neural, "Heatsink": keys.filter { $0.hasPrefix("Th0") }]
    }

    /// The name that macOS gives the fastest cores: "Performance" on M1 to M4. Apple calls them "Super" on some later
    /// chips.
    public static let fastestCoreName: String = {
        var size = 0
        guard sysctlbyname("hw.perflevel0.name", nil, &size, nil, 0) == 0, size > 0 else { return "Performance" }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.perflevel0.name", &buf, &size, nil, 0) == 0 else { return "Performance" }
        let name = String(cString: buf)
        return name.isEmpty ? "Performance" : name
    }()

    /// A core that is not in use can give a value that is not a temperature. On an M2 Pro these values are
    /// below 10 °C. So only readings from 15 °C count.
    static func hottest(_ readings: [Double]) -> Double? {
        readings.filter { $0 >= 15 && $0 < 130 }.max()
    }

    /// True if this Mac has keys for the group. A group with keys has no reading while its cores are off.
    public static func hasGroup(_ key: String) -> Bool { !keys(ofGroup: key).isEmpty }

    private static func groupSensor(_ key: String) -> Sensor? {
        guard let group = sensorGroups.first(where: { $0.key == key }),
              let c = hottest(keys(ofGroup: key).compactMap(double)) else { return nil }
        return Sensor(key: key, name: group.name, celsius: c)
    }

    private static func cpuSensor() -> Sensor? {
        if isAppleSilicon { return groupSensor(cpuKey) }
        guard let c = double("TCXC"), c > 0, c < 130 else { return nil }
        return Sensor(key: "TCXC", name: "CPU die", celsius: c)
    }

    public static func sensors() -> [Sensor] {
        sensorGroups.compactMap { groupSensor($0.key) } + (isAppleSilicon ? appleSiliconSensors : knownSensors).compactMap { s in
            guard let c = double(s.key), c > 0, c < 130 else { return nil }
            return Sensor(key: s.key, name: s.name, celsius: c)
        }
    }

    /// With `allSensors` false, only the CPU sensor is read. The alerts need only that one.
    /// With `measureSpeed` false, the speed, the power, the battery and the charger are not read. With `fans` given, the fans are not read and the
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
        if !measureSpeed { PowerMeter.sampleSMC() }
        // The same order as before the charger: the speed, then the power. The charger needs the power read first.
        let speed = measureSpeed ? CPUSpeed.measure(now: now) : nil
        let power = measureSpeed ? PowerMeter.read() : []
        return Snapshot(date: now, cpuCelsius: cpu, sensors: sensors, fans: knownFans ?? fans(), pressure: .current(),
                        speed: speed, power: power, battery: measureSpeed ? BatteryMeter.read() : nil,
                        charger: measureSpeed ? ChargerMeter.read(inWatts: PowerMeter.chargerWatts, batteryOutWatts: PowerMeter.batteryOutWatts) : nil,
                        macOSSpeedLimit: CPUSpeed.macOSLimit())
    }
}
