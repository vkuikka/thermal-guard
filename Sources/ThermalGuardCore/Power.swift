import Foundation
import CPUSpeed

/// The power that a part of the Mac used, on average since the reading before.
public struct PowerReading: Equatable, Sendable, Identifiable {
    /// One of `PowerMeter.parts`. The app saves the highest power of each part under this name.
    public let part: String
    public let watts: Double
    public var id: String { part }

    public init(part: String, watts: Double) {
        self.part = part
        self.watts = watts
    }
}

/// Reads the power. On Apple silicon the chip counts the energy that the CPU, the GPU, the memory and the Neural
/// Engine use (IOReport, group "Energy Model"), and the app divides it by the time since the reading before. On Intel
/// the chip counts the energy of the whole chip and of the graphics (IOReport, group "pmtelemetry_cpu"), and the CPU
/// is the chip without the graphics. The SMC
/// gives the total power of the Mac ("PSTR") and on Intel the power of the CPU and the GPU.
public enum PowerMeter {
    public static let total = "Total"
    /// The total minus the parts that the chip counts: everything else in the Mac.
    public static let rest = "Rest of the Mac"
    /// The power that comes in from the charger. Not one of `parts`: it is on the Power tab in its own box.
    public static let charger = "Charger"
    /// The power that the battery gives. Not one of `parts` either.
    public static let batteryOut = "Battery"
    /// Display order.
    public static let parts = chipParts + [rest, total]
    /// The parts in the order of the ENERGY_ constants in cpu_speed.h.
    static let chipParts = ["CPU", "GPU", "Memory", "Neural Engine"]

    /// SMC keys with power in watts, by part. The app reads the first key of each part that the Mac has. "PCPC" and
    /// "PCPG" are Intel only, and Stats and iStat Menus read them. A 2020 MacBook Pro with an i5-1038NG7 has neither.
    /// There "PC0R" went from 12 to 25 W under CPU load.
    static let smcKeys: [(key: String, part: String)] = [
        ("PCPC", "CPU"), ("PC0R", "CPU"), ("PCPG", "GPU"), ("PSTR", total), ("PDTR", charger), ("PPBR", batteryOut),
    ]

    private static let lock = NSLock()
    private static var lastRead: TimeInterval = 0
    private static var lastWatts: [String: Double] = [:]
    private static var lastChargerWatts: Double?
    private static var lastBatteryWatts: Double?
    /// The power that the battery gives, on average over the same time as the last `read()` (SMC key "PPBR"). About
    /// 0.6 W while the battery is full or held at 80%, and 0 while it charges is not checked.
    public static var batteryOutWatts: Double? { lock.withLock { lastBatteryWatts } }
    /// The power from the charger, on average over the same time as the last `read()`. Nil on a Mac without "PDTR".
    /// On an i5-1038NG7 on battery it reads 0.
    public static var chargerWatts: Double? { lock.withLock { lastChargerWatts } }
    /// The SMC keys that this Mac has. Read once, so the app does not ask for missing keys on each tick.
    static let presentKeys = firstPresent(smcKeys) { SMCReader.double($0) != nil }
    /// True when the CPU power is from "PC0R", the whole CPU chip. It rose from 15 to 24 W under a GPU load alone.
    /// On Intel the CPU power is from the chip's counters, when macOS has them, and then it does not include the graphics.
    public static var cpuIncludesGraphics: Bool { !counts && presentKeys.contains { $0.key == "PC0R" } }

    /// The first key of each part for which `has` is true.
    static func firstPresent(_ keys: [(key: String, part: String)], has: (String) -> Bool) -> [(key: String, part: String)] {
        var parts = Set<String>()
        return keys.filter { k in !parts.contains(k.part) && has(k.key) && parts.insert(k.part).inserted }
    }
    /// The SMC readings since the last `read()`, added up by part.
    private static var smcSums: [String: (watts: Double, count: Int)] = [:]
    private static let counts: Bool = {
        guard energy_open() != 0 else { return false }
        lastRead = ProcessInfo.processInfo.systemUptime
        return true
    }()

    /// Reads the SMC power keys and adds them to the average since the last `read()`. The SMC gives the power at one
    /// moment, and the chip counts energy over the whole time. The app calls this on each tick, every 2 s, so the
    /// total is an average over about the same time as the chip parts. Call it from the queue that reads the SMC.
    public static func sampleSMC() {
        let readings = presentKeys.compactMap { k -> (String, Double)? in
            guard let w = SMCReader.double(k.key), w >= 0, w < 1000 else { return nil }
            return (k.part, w)
        }
        lock.withLock {
            for (part, w) in readings {
                let s = smcSums[part] ?? (0, 0)
                smcSums[part] = (s.watts + w, s.count + 1)
            }
        }
    }

    /// Reads all parts. A part without a reading is not in the list. Call it from the queue that reads the SMC.
    public static func read() -> [PowerReading] {
        sampleSMC()
        let chip = chipWatts()
        let smc: [PowerReading] = lock.withLock {
            defer { smcSums = [:] }
            lastChargerWatts = smcSums[charger].map { $0.watts / Double($0.count) }
            lastBatteryWatts = smcSums[batteryOut].map { $0.watts / Double($0.count) }
            return smcSums.compactMap { part, s in
                chip[part] == nil && s.count > 0 ? PowerReading(part: part, watts: s.watts / Double(s.count)) : nil
            }
        }
        // On Intel the chip counts only the CPU and the GPU, so the rest would be most of the total. It is not shown.
        return combine(chip: chip, smc: smc, addRest: SMCReader.isAppleSilicon)
    }

    /// The middle value. The app shows the rest of the Mac as the median of its last three readings: when the load
    /// changes, one reading of the rest is off by up to 20 W, because the SMC total lags about a second behind the
    /// chip. The real rest changes slowly.
    public static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// Sets the rest of the Mac to `rest`, and the total to the sum of all parts, so the parts that the app shows add
    /// up to the total. The app passes the median of the last readings of the rest.
    public static func withRest(_ readings: [PowerReading], rest: Double) -> [PowerReading] {
        let chipSum = readings.filter { chipParts.contains($0.part) }.map(\.watts).reduce(0, +)
        return readings.map { r in
            switch r.part {
            case PowerMeter.rest: return PowerReading(part: r.part, watts: rest)
            case total: return PowerReading(part: r.part, watts: chipSum + rest)
            default: return r
            }
        }
    }

    /// Puts the readings in display order. With chip readings and a total, adds the rest of the Mac. The SMC lags
    /// about a second behind the chip, so the rest can come out below 0 for a moment when the load changes. Then it
    /// is 0.
    static func combine(chip: [String: Double], smc: [PowerReading], addRest: Bool = true) -> [PowerReading] {
        var all = chip.map { PowerReading(part: $0.key, watts: $0.value) } + smc
        if !chip.isEmpty, let i = all.firstIndex(where: { $0.part == total }) {
            // When a load starts, the SMC total lags 1 to 2 s behind the chip, and was 5 W while the CPU used 15 W.
            // The total is at least the sum of the parts.
            let chipSum = chip.values.reduce(0, +)
            all[i] = PowerReading(part: total, watts: max(all[i].watts, chipSum))
            if addRest { all.append(PowerReading(part: rest, watts: all[i].watts - chipSum)) }
        }
        return parts.compactMap { p in all.first { $0.part == p } }
    }

    /// The power of the parts that the chip counts, by part. Less than 0.1 s after a reading, the time is too short
    /// for an average, and the app gets that reading again.
    private static func chipWatts() -> [String: Double] {
        lock.lock()
        defer { lock.unlock() }
        guard counts else { return [:] }
        let now = ProcessInfo.processInfo.systemUptime
        let seconds = now - lastRead
        guard seconds >= 0.1 else { return lastWatts }
        var joules = [Double](repeating: -1, count: Int(ENERGY_PARTS))
        guard energy_read(&joules) == 0 else { return [:] }
        lastRead = now
        lastWatts = [:]
        for (i, j) in joules.enumerated() where j >= 0 { lastWatts[chipParts[i]] = j / seconds }
        return lastWatts
    }
}

/// The highest power that the app has seen for each part. The power bars are full at these values. The chip does
/// not tell its own maximum.
public struct PowerPeaks: Codable, Equatable, Sendable {
    public private(set) var watts: [String: Double] = [:]

    public init() {}

    /// Returns true if a peak changed.
    @discardableResult
    public mutating func add(_ readings: [PowerReading]) -> Bool {
        var changed = false
        for r in readings where r.watts > (watts[r.part] ?? 0) {
            watts[r.part] = r.watts
            changed = true
        }
        return changed
    }

    /// The reading in percent of the highest power of its part, from 0 to 100. 0 for a part that never used power,
    /// such as the Neural Engine of a Mac that never ran a model.
    public func percent(_ r: PowerReading) -> Double {
        guard let peak = watts[r.part], peak > 0 else { return 0 }
        return min(100, max(0, r.watts / peak * 100))
    }
}
