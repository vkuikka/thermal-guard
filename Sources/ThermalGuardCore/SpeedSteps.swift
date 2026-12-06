import Foundation
import IOKit
import CPUSpeed

/// Apple silicon only. A core runs at one of a few speed steps, and macOS counts how long the cores spend at each step.
/// The chip's power manager ("pmgr" in the I/O Registry) has a table with the speed of each step. The app reads the
/// fastest cores, the performance cores or the super cores of an M5, and the efficiency cores.
enum SpeedSteps {
    private static let stepCounts: (fast: Int, efficiency: Int) = {
        guard SMCReader.isAppleSilicon else { return (0, 0) }
        let fast = Int(core_states_open())
        return (fast, fast > 0 ? Int(core_states_efficiency_steps()) : 0)
    }()

    private static let picked: (fast: [Double]?, efficiency: [Double]?) = stepCounts.fast > 0
        ? pickTables(tables(), fastSteps: stepCounts.fast, efficiencySteps: stepCounts.efficiency) : (nil, nil)

    /// The speed of each step of the fastest cores in GHz, slowest first. Nil if macOS has no step counts, or if no
    /// table has as many steps.
    static let ghz: [Double]? = picked.fast

    /// The same for the efficiency cores. Nil if the chip has none.
    static let efficiencyGHz: [Double]? = picked.efficiency

    /// The tables of the fastest cores and of the efficiency cores. The table of the efficiency cores is one that is
    /// not the same as the table of the fastest cores.
    static func pickTables(_ tables: [[Double]], fastSteps: Int, efficiencySteps: Int)
        -> (fast: [Double]?, efficiency: [Double]?) {
        let fast = pickTable(tables, steps: fastSteps)
        let efficiency = efficiencySteps > 0 ? pickTable(tables.filter { $0 != fast }, steps: efficiencySteps) : nil
        return (fast, efficiency)
    }

    private static let lock = NSLock()

    /// The highest speed that a fastest core and an efficiency core ran at since the last call, and how long the cores
    /// of each kind were busy. Nil if macOS has no counts.
    static func read(now: Date) -> SpeedReading? {
        guard let ghz else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let eSteps = efficiencyGHz ?? []
        var fast = [Int64](repeating: 0, count: ghz.count)
        var eff = [Int64](repeating: 0, count: max(1, eSteps.count))
        guard core_states_read(&fast, Int32(ghz.count), &eff, Int32(eSteps.count)) == 0 else { return nil }
        // macOS counts in ticks of 24 MHz.
        return SpeedReading(date: now, ghz: highestGHz(ticks: fast, steps: ghz),
                            efficiencyGHz: highestGHz(ticks: eff, steps: eSteps),
                            busySeconds: Double(fast.reduce(0, +)) / 24e6,
                            efficiencyBusySeconds: eSteps.isEmpty ? 0 : Double(eff.reduce(0, +)) / 24e6)
    }

    /// The highest step with any time in it.
    static func highestGHz(ticks: [Int64], steps: [Double]) -> Double? {
        steps.indices.last { $0 < ticks.count && ticks[$0] > 0 }.map { steps[$0] }
    }

    /// Of the tables with one speed for each step, the one with the highest top speed. The power manager has tables for
    /// other parts too, and on an M2 Pro one table for each cluster of performance cores.
    static func pickTable(_ tables: [[Double]], steps: Int) -> [Double]? {
        tables.filter { $0.count == steps && zip($0, $0.dropFirst()).allSatisfy { $0 < $1 } }
            .max { ($0.last ?? 0) < ($1.last ?? 0) }
    }

    /// The speeds of a table in GHz. A table is pairs of 4-byte little-endian numbers: the speed and the voltage. M1 to
    /// M3 give the speed in Hz and M4 and later in kHz. A CPU speed in Hz is above 10^8, and in kHz below.
    static func speeds(_ data: [UInt8]) -> [Double] {
        stride(from: 0, to: data.count - 7, by: 8).map { i in
            let v = Double(UInt32(data[i]) | UInt32(data[i + 1]) << 8 | UInt32(data[i + 2]) << 16 | UInt32(data[i + 3]) << 24)
            return v > 1e8 ? v / 1e9 : v / 1e6
        }
    }

    /// The speed tables of the power manager: keys like "voltage-states5-sram". The node is "pmgr" on M1 to M5 and
    /// "pmgr-child" on M6.
    static func tables() -> [[Double]] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &iter) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iter) }
        var result: [[Double]] = []
        while case let entry = IOIteratorNext(iter), entry != 0 {
            defer { IOObjectRelease(entry) }
            var name = [CChar](repeating: 0, count: 128)
            guard IORegistryEntryGetName(entry, &name) == KERN_SUCCESS,
                  String(cString: name).hasPrefix("pmgr") else { continue }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any] else { continue }
            for (key, value) in dict where key.hasPrefix("voltage-states") && key.hasSuffix("-sram") {
                if let data = value as? Data { result.append(speeds([UInt8](data))) }
            }
        }
        return result
    }
}
