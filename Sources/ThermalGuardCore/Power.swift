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
/// Engine use (IOReport, group "Energy Model"), and the app divides it by the time since the reading before. The SMC
/// gives the power of the whole Mac ("PSTR") and on Intel the power of the CPU and the GPU.
public enum PowerMeter {
    public static let parts = ["CPU", "GPU", "Memory", "Neural Engine", "Whole Mac"]

    /// SMC keys with power in watts, by part. "PCPC" and "PCPG" are Intel only. Stats and iStat Menus read these.
    static let smcKeys: [(key: String, part: String)] = [("PCPC", "CPU"), ("PCPG", "GPU"), ("PSTR", "Whole Mac")]

    private static let lock = NSLock()
    private static var lastRead: TimeInterval = 0
    private static var lastWatts: [String: Double] = [:]
    private static let counts: Bool = {
        guard SMCReader.isAppleSilicon, energy_open() != 0 else { return false }
        lastRead = ProcessInfo.processInfo.systemUptime
        return true
    }()

    /// Reads all parts. A part without a reading is not in the list. Call it from the queue that reads the SMC.
    public static func read() -> [PowerReading] {
        let chip = chipWatts()
        let smc = smcKeys.compactMap { k -> PowerReading? in
            guard chip[k.part] == nil, let w = SMCReader.double(k.key), w >= 0, w < 1000 else { return nil }
            return PowerReading(part: k.part, watts: w)
        }
        let all = chip.map { PowerReading(part: $0.key, watts: $0.value) } + smc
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
        for (i, j) in joules.enumerated() where j >= 0 { lastWatts[parts[i]] = j / seconds }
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
