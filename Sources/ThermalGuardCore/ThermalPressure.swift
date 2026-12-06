import Foundation
import SMC

/// How hot macOS thinks the Mac is ("thermal pressure" in Apple's APIs). The level is a warning, not a measured slowdown.
/// Crash reports record it as "thermalPressureLevel" with the raw names nominal, moderate, heavy, trapping, sleeping.
public enum ThermalPressure: Int, Comparable, CaseIterable, Codable, Sendable {
    case nominal = 0, moderate, heavy, trapping, sleeping

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .nominal: "Normal"
        case .moderate: "Raised"
        case .heavy: "High"
        case .trapping: "Maximum"
        case .sleeping: "Overheated"
        }
    }

    /// What macOS does at this level.
    public var explanation: String {
        switch self {
        case .nominal: "The Mac is not hot."
        case .moderate: "The Mac is warmer than normal. macOS may start to lower the CPU speed."
        case .heavy: "macOS lowers the CPU speed to cool the Mac."
        case .trapping: "macOS lowers the CPU speed a lot to cool the Mac."
        case .sleeping: "macOS puts the Mac to sleep to cool it."
        }
    }

    private static var token: Int32 = -1

    public static func current() -> ThermalPressure {
        if token == -1 {
            guard notify_register_check("com.apple.system.thermalpressurelevel", &token) == NOTIFY_STATUS_OK else {
                return fromProcessInfo()
            }
        }
        var state: UInt64 = 0
        guard notify_get_state(token, &state) == NOTIFY_STATUS_OK else { return fromProcessInfo() }
        return ThermalPressure(rawValue: Int(state)) ?? fromProcessInfo()
    }

    private static func fromProcessInfo() -> ThermalPressure {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .moderate
        case .serious: .heavy
        case .critical: .trapping
        @unknown default: .nominal
        }
    }
}
