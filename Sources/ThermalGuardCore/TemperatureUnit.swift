import Foundation

/// Unit for showing temperatures. The app stores and compares all temperatures in °C.
public enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius = "°C", fahrenheit = "°F"
    public var id: String { rawValue }

    static let defaultsKey = "temperatureUnit"

    public static var current: TemperatureUnit {
        get { UserDefaults.standard.string(forKey: defaultsKey).flatMap(TemperatureUnit.init) ?? .celsius }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey) }
    }

    public func convert(_ celsius: Double) -> Double {
        self == .celsius ? celsius : celsius * 9 / 5 + 32
    }

    /// Converts a value in this unit back to °C.
    public func toCelsius(_ value: Double) -> Double {
        self == .celsius ? value : (value - 32) * 5 / 9
    }

    /// How many °C one step of 1 degree in this unit is.
    public var stepInCelsius: Double { self == .celsius ? 1 : 5.0 / 9.0 }

    public func format(_ celsius: Double?) -> String {
        guard let celsius else { return "--" }
        return "\(Int(convert(celsius).rounded()))\(rawValue)"
    }
}
