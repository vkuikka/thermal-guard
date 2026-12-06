import Foundation

public enum AlertLevel: Int, Comparable {
    case normal, warning, critical
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct AlertSettings: Codable, Equatable {
    /// The CPU must stay above a threshold this long before an alert. Short turbo spikes are normal.
    public static let holdSeconds: TimeInterval = 5
    /// macOS heat level that gives a warning. Past WindowServer crashes on this Mac were at Raised and High.
    public static let warningPressure = ThermalPressure.heavy
    public static let criticalPressure = ThermalPressure.trapping
    /// An alert ends only when the CPU is this many degrees below the threshold.
    public static let hysteresis: Double = 5
    public var warningCelsius: Double = 90
    public var criticalCelsius: Double = 98

    public init() {}
}

/// Turns sensor readings into an alert level. It has no I/O.
public struct AlertEvaluator {
    public var settings: AlertSettings
    public private(set) var level: AlertLevel = .normal
    private var warningSince: Date?
    private var criticalSince: Date?

    public init(settings: AlertSettings = AlertSettings()) { self.settings = settings }

    @discardableResult
    public mutating func update(cpu: Double?, pressure: ThermalPressure, now: Date) -> AlertLevel {
        let s = settings
        let h = AlertSettings.hysteresis
        let warnLimit = level >= .warning ? s.warningCelsius - h : s.warningCelsius
        let critLimit = level >= .critical ? s.criticalCelsius - h : s.criticalCelsius

        warningSince = (cpu ?? 0) >= warnLimit ? (warningSince ?? now) : nil
        criticalSince = (cpu ?? 0) >= critLimit ? (criticalSince ?? now) : nil

        var tempLevel = AlertLevel.normal
        if let t = warningSince, now.timeIntervalSince(t) >= AlertSettings.holdSeconds || level >= .warning { tempLevel = .warning }
        if let t = criticalSince, now.timeIntervalSince(t) >= AlertSettings.holdSeconds || level >= .critical { tempLevel = .critical }

        var pressureLevel = AlertLevel.normal
        if pressure >= AlertSettings.warningPressure { pressureLevel = .warning }
        if pressure >= AlertSettings.criticalPressure { pressureLevel = .critical }

        level = max(tempLevel, pressureLevel)
        return level
    }
}
