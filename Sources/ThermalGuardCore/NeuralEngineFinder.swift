import Foundation

/// Finds the temperature sensors of the Neural Engine from readings of all temperature keys that the app takes during
/// the stress test. No published table names these sensors. macOS switches the Neural Engine off while no app uses it,
/// and its sensors then give values that are not temperatures: on an M2 Pro, `Ta0V` and `Ta0W` give 0 and 9.5. So a
/// key counts when it gives a temperature in every reading late in the Neural Engine step, and an "off" value, below
/// 15 °C, in every reading of the idle, CPU and GPU steps. The stress test and the "Find sensor" button both use it. Values such as 256, which `TCMz` gives now and then, are neither.
public struct NeuralEngineFinder: Sendable {
    /// Readings during the idle, CPU and GPU steps.
    public private(set) var otherReadings: [[String: Double]] = []
    /// Readings from `startSeconds` into the Neural Engine step on.
    public private(set) var neuralReadings: [[String: Double]] = []
    /// The highest power of the Neural Engine in those readings.
    public private(set) var neuralWatts = 0.0

    /// Vision loads its model at the start of the step, so the Neural Engine starts a moment later. Readings before
    /// this are not used.
    public static let startSeconds = 3.0
    /// Below this power the Neural Engine did not run, for example because Vision used the GPU, and the readings
    /// cannot tell. On an M2 Pro the step makes it use 1.3 to 1.7 W.
    public static let minimumWatts = 0.3

    public init() {}

    /// Adds a reading of all temperature keys. `neuralWatts` is the Neural Engine's power at the same tick.
    public mutating func add(_ temperatures: [String: Double], step: StressTest.Step, secondsIntoStep: Double,
                             neuralWatts: Double?) {
        switch step {
        case .idle, .cpu, .gpu:
            otherReadings.append(temperatures)
        case .neuralEngine where secondsIntoStep >= Self.startSeconds:
            neuralReadings.append(temperatures)
            self.neuralWatts = max(self.neuralWatts, neuralWatts ?? 0)
        default:
            break
        }
    }

    /// The keys of the Neural Engine's sensors, sorted. Empty when no key behaves like one. Nil when the readings
    /// cannot tell: fewer than 2 readings of the Neural Engine step, none of the other steps, or the Neural Engine
    /// used too little power.
    public func keys() -> [String]? {
        guard neuralReadings.count >= 2, !otherReadings.isEmpty, neuralWatts >= Self.minimumWatts else { return nil }
        let candidates = Set(neuralReadings[0].keys)
        return candidates.filter { key in
            neuralReadings.allSatisfy { Self.isTemperature($0[key]) }
                && otherReadings.allSatisfy { Self.isOff($0[key]) }
        }.sorted()
    }

    /// The same range that `SMCReader` uses for the cores.
    static func isTemperature(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value >= 15 && value < 130
    }

    /// A sensor of a part that is switched off gives a value below 15 °C. On an M2 Pro it is 0 or 9.5.
    static func isOff(_ value: Double?) -> Bool {
        guard let value else { return false }
        return value < 15
    }
}
