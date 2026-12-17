import Foundation
import ThermalGuardCore

/// Made-up readings for screenshots: `ThermalGuard --demo`. In demo mode the app does not read the
/// sensors, does not change the fans, does not send alerts and does not learn the CPU speed. The readings have the
/// sensors and power parts of the kind of Mac the app runs on: Apple silicon or Intel.
@MainActor
enum Demo {
    nonisolated static let isOn = CommandLine.arguments.contains("--demo")

    /// The last 6 hours of readings, made when the app starts.
    /// With `--demo-sleep` the Mac slept from 5 to 2 minutes ago, so the charts show the stripes for sleep.
    static let history: [Sample] = makeHistory(now: Date()).filter { s in
        !CommandLine.arguments.contains("--demo-sleep") || !(120...300).contains(-s.date.timeIntervalSinceNow)
    }
    /// The CPU temperature now is the last reading of the history.
    static var cpu: Double { history.last?.cpu ?? 55 }
    /// CPU speed now, in percent of the top speed.
    static var speedPercent: Double? { history.last?.speedPercent }

    /// Times of heavy work, in minutes before now, with how hard the CPU works (1 is full load).
    /// The last one is a build in Xcode that heats the CPU close to the warning line.
    private static let loads: [(from: Double, to: Double, load: Double)] = [
        (250, 232, 0.6), (150, 141, 0.8), (52, 47, 0.5), (13, 7.5, 1),
    ]

    /// Steps forward 2 s at a time. The temperature moves toward a target that depends on the load.
    /// It heats up in about 15 s and cools down in about 45 s. Above 78°C macOS lowers the CPU speed.
    private static func makeHistory(now: Date) -> [Sample] {
        let step = Monitor.interval
        var celsius = 54.0
        return stride(from: Monitor.historyLength, through: 0, by: -step).map { age in
            let m = age / 60
            let load = loads.first { m <= $0.from && m >= $0.to }?.load ?? 0
            let calm = 53 + 3 * sin(m / 23) + 1.5 * sin(m / 3.1) + 0.8 * sin(m * 1.7)
            let target = calm + load * (33 + 1.5 * sin(m * 5.3) + sin(m * 11))
            celsius += (target - celsius) * (1 - exp(-step / (target > celsius ? 15 : 45)))
            let speed = 99.2 + 0.6 * sin(m * 2.3) - max(0, celsius - 78) * 2.4 + (load > 0 ? sin(m * 7) : 0)
            return Sample(date: now.addingTimeInterval(-age), cpu: celsius, speedPercent: min(100, speed))
        }
    }

    static func snapshot(now: Date, curve: FanCurve) -> Snapshot {
        let cpu = self.cpu
        let appleSilicon = SMCReader.isAppleSilicon
        let celsius: [String: Double] = appleSilicon ? [
            "CPU": cpu, "Pcores": cpu, "Ecores": cpu - 9, "GPU": cpu - 8, "Memory": 44, "Neural": 41, "TH0a": 36,
            "TW0P": 43, "TCHP": 33, "TB0T": 31, "Ts0P": 29, "TaLP": 34, "TaRF": 35, "Heatsink": 40, "TPDX": 37,
            "TaLT": 30, "TaRT": 31, "TAOL": 26,
        ] : [
            "TCXC": cpu, "TC1C": cpu - 2, "TC2C": cpu + 1, "TC3C": cpu - 1, "TC4C": cpu, "TC0P": cpu - 9,
            "TCGC": cpu - 4, "TCSA": cpu - 6, "TM0P": 46, "TPCD": 53, "TH0a": 38, "TB0T": 31, "TW0P": 47,
            "Ts0P": 29, "TA0V": 26,
        ]
        let names = appleSilicon ? sensorGroups + appleSiliconSensors : knownSensors
        let sensors = names.compactMap { s in celsius[s.key].map { Sensor(key: s.key, name: s.name, celsius: $0) } }
        let limits = [(1250.0, 6336.0), (1350.0, 6864.0)]
        let fans = limits.enumerated().map { i, l in
            let rpm = Fan(index: i, rpm: 0, targetRPM: 0, minRPM: l.0, maxRPM: l.1, isManual: false)
                .rpm(percent: curve.percent(at: cpu))
            return Fan(index: i, rpm: rpm, targetRPM: rpm, minRPM: l.0, maxRPM: l.1, isManual: true)
        }
        // The CPU power rises with the temperature, from about 3 W at 55°C to 28 W at 90°C.
        let cpuWatts = max(1.5, 3 + (cpu - 55) * 0.7)
        let power: [PowerReading]
        if appleSilicon {
            // The parts in the order that the app shows them. The total is the sum of the parts.
            let parts = [("CPU", cpuWatts), ("GPU", 0.8 + cpuWatts * 0.1), ("Memory", 0.3 + cpuWatts * 0.05),
                         ("Neural Engine", 0.3), (PowerMeter.rest, 5.5)]
            power = parts.map { PowerReading(part: $0.0, watts: $0.1) }
                + [PowerReading(part: PowerMeter.total, watts: parts.map(\.1).reduce(0, +))]
        } else {
            power = [PowerReading(part: "CPU", watts: cpuWatts), PowerReading(part: "GPU", watts: 1.2 + cpuWatts * 0.1),
                     PowerReading(part: PowerMeter.total, watts: 9 + cpuWatts * 1.2)]
        }
        let battery = BatteryReading(percent: 82, wattHours: 57, onBattery: true, charging: false, macOSMinutesLeft: 312)
        return Snapshot(date: now, cpuCelsius: cpu, sensors: sensors, fans: fans, pressure: .nominal,
                        speed: nil, power: power, battery: battery, macOSSpeedLimit: nil)
    }

    static let powerPeaks: PowerPeaks = {
        var p = PowerPeaks()
        if SMCReader.isAppleSilicon {
            p.add([PowerReading(part: "CPU", watts: 24), PowerReading(part: "GPU", watts: 17),
                   PowerReading(part: "Memory", watts: 1.6), PowerReading(part: "Neural Engine", watts: 2),
                   PowerReading(part: PowerMeter.rest, watts: 15), PowerReading(part: PowerMeter.total, watts: 56)])
        } else {
            p.add([PowerReading(part: "CPU", watts: 31), PowerReading(part: "GPU", watts: 6), PowerReading(part: PowerMeter.total, watts: 48)])
        }
        return p
    }()

    /// A cooler curve than the default, so the default curve shows behind it.
    static let curve = FanCurve(
        points: [.init(celsius: 40, percent: 0), .init(celsius: 60, percent: 30),
                 .init(celsius: 75, percent: 70), .init(celsius: 85, percent: 100)],
        rampUpSeconds: 4, rampDownSeconds: 30)

    static let apps = [
        AppUsage(name: "Xcode", appPath: "/Applications/Xcode.app", percent: 21),
        AppUsage(name: "Safari", appPath: "/System/Cryptexes/App/System/Applications/Safari.app", percent: 9),
        AppUsage(name: "Preview", appPath: "/System/Applications/Preview.app", percent: 6),
        AppUsage(name: "Photos", appPath: "/System/Applications/Photos.app", percent: 4),
        AppUsage(name: "Music", appPath: "/System/Applications/Music.app", percent: 2),
        AppUsage(name: "Mail", appPath: "/System/Applications/Mail.app", percent: 1),
        AppUsage(name: "Finder", appPath: "/System/Library/CoreServices/Finder.app", percent: 1),
    ]
}
