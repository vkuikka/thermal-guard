import Foundation

/// Learns the normal top CPU speed. This is the highest speed that the CPU reaches when it is cool.
/// The app shows CPU speed as a percent of this value. 100% means that heat does not slow the CPU.
///
/// Readings are counted in 0.1 GHz steps. A step counts as reached only after `minCount` readings,
/// so one unusual reading does not change the reference.
public struct SpeedReference: Codable, Equatable {
    public static let coolBelowCelsius = 60.0
    public static let minCount = 3

    /// Number of cool readings per 0.1 GHz step. The key is the speed in units of 0.1 GHz.
    public private(set) var counts: [Int: Int] = [:]

    public init() {}

    public mutating func add(ghz: Double, cpuCelsius: Double) {
        guard cpuCelsius < Self.coolBelowCelsius, ghz > 0 else { return }
        counts[Int((ghz * 10).rounded()), default: 0] += 1
    }

    /// The highest step with enough readings, in GHz. Nil until there are enough cool readings.
    public var ghz: Double? {
        counts.filter { $0.value >= Self.minCount }.keys.max().map { Double($0) / 10 }
    }
}
