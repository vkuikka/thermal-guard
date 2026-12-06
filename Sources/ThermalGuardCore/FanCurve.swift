import Foundation

/// Fan speed for each CPU temperature, and how fast the fans may change speed.
/// The speed is a percent of each fan's range: 0% is the fan's min speed and 100% its max speed.
public struct FanCurve: Codable, Equatable, Sendable {
    public struct Point: Codable, Equatable, Sendable {
        public var celsius: Double
        public var percent: Double

        public init(celsius: Double, percent: Double) {
            self.celsius = celsius
            self.percent = percent
        }
    }

    /// Sorted by temperature.
    public var points: [Point]
    /// Seconds for the fans to go from the min to the max speed. 0 means at once.
    public var rampUpSeconds: Double
    /// Seconds for the fans to go from the max to the min speed. 0 means at once.
    public var rampDownSeconds: Double

    public init(points: [Point], rampUpSeconds: Double, rampDownSeconds: Double) {
        self.points = points
        self.rampUpSeconds = rampUpSeconds
        self.rampDownSeconds = rampDownSeconds
    }

    public static let standard = FanCurve(
        points: [.init(celsius: 50, percent: 0), .init(celsius: 65, percent: 20),
                 .init(celsius: 80, percent: 60), .init(celsius: 92, percent: 100)],
        rampUpSeconds: 4, rampDownSeconds: 20)

    /// Temperatures that the points can have.
    public static let celsiusRange: ClosedRange<Double> = 30...100

    /// Returns the speed for a temperature. It is a straight line between two points. Below the first point
    /// the speed is that of the first point, and above the last point that of the last point.
    public func percent(at celsius: Double) -> Double {
        guard let first = points.first, let last = points.last else { return 0 }
        if celsius <= first.celsius { return first.percent }
        if celsius >= last.celsius { return last.percent }
        for (a, b) in zip(points, points.dropFirst()) where celsius <= b.celsius {
            guard b.celsius > a.celsius else { return b.percent }
            return a.percent + (b.percent - a.percent) * (celsius - a.celsius) / (b.celsius - a.celsius)
        }
        return last.percent
    }

    /// Moves the speed from `current` toward `target`. In `seconds`, it changes by at most the part
    /// of the full range that the ramp time allows.
    public func ramp(from current: Double, to target: Double, seconds: Double) -> Double {
        let ramp = target > current ? rampUpSeconds : rampDownSeconds
        guard ramp > 0 else { return target }
        let step = 100 * seconds / ramp
        return target > current ? min(target, current + step) : max(target, current - step)
    }

    /// Moves point `index` to a new place. It stays between its neighbors and inside the ranges.
    public mutating func move(_ index: Int, celsius: Double, percent: Double) {
        guard points.indices.contains(index) else { return }
        let low = index > 0 ? points[index - 1].celsius + 1 : Self.celsiusRange.lowerBound
        let high = index < points.count - 1 ? points[index + 1].celsius - 1 : Self.celsiusRange.upperBound
        points[index].celsius = min(max(celsius.rounded(), low), high)
        points[index].percent = min(max(percent.rounded(), 0), 100)
    }
}

extension Fan {
    /// The rpm for a percent of this fan's range, rounded to 50 rpm.
    public func rpm(percent: Double) -> Double {
        let rpm = minRPM + (maxRPM - minRPM) * min(max(percent, 0), 100) / 100
        return (rpm / 50).rounded() * 50
    }

    /// Where the current speed is in this fan's range, in percent.
    public var rangePercent: Double {
        maxRPM > minRPM ? min(max((rpm - minRPM) / (maxRPM - minRPM) * 100, 0), 100) : 0
    }
}
