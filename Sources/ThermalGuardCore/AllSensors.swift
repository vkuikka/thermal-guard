import Foundation
import SMC

/// One row of the All Sensors window.
public struct SensorListItem: Identifiable, Equatable, Sendable {
    public enum Source: String, Sendable {
        case macOS = "macOS", smc = "SMC"
    }

    public enum Kind: String, CaseIterable, Sendable {
        case temperature = "Temperature", power = "Power", voltage = "Voltage", current = "Current", fan = "Fan"
    }

    public let id: String
    public let source: Source
    /// The SMC key. For a macOS sensor, its location code.
    public let key: String
    /// The name that macOS gives the sensor. SMC keys have no names.
    public let name: String
    public let kind: Kind
    public let value: Double?
    /// The rows of the app that show this key, for example "CPU, Performance cores".
    public let shownAs: String

    public init(id: String, source: Source, key: String, name: String, kind: Kind, value: Double?, shownAs: String) {
        self.id = id
        self.source = source
        self.key = key
        self.name = name
        self.kind = kind
        self.value = value
        self.shownAs = shownAs
    }
}

/// Reads every sensor that the app can find, for the All Sensors window.
public enum AllSensors {
    /// Reads all sensors. Call it from the queue that reads the SMC. The first call lists the SMC keys, which takes
    /// about 0.4 s.
    public static func read() -> [SensorListItem] {
        macOSSensors() + smcSensors()
    }

    /// The temperature sensors that macOS names, for example "PMU tdie1". On an M2 Pro there are 63. Two chips there
    /// have sensors with the same names and codes, so the second of each gets " (2)".
    static func macOSSensors() -> [SensorListItem] {
        var buffer = [HIDTemperature](repeating: HIDTemperature(), count: 256)
        let count = Int(hid_temperatures(&buffer, Int32(buffer.count)))
        let sensors = buffer.prefix(count).filter { $0.name.0 != 0 }.sorted { $0.registryID < $1.registryID }
        var seen: [String: Int] = [:]
        return sensors.map { t in
            var nameBytes = t.name
            let name = withUnsafeBytes(of: &nameBytes) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let key = code(t.location)
            let n = (seen[name + key] ?? 0) + 1
            seen[name + key] = n
            return SensorListItem(id: "macOS \(t.registryID)", source: .macOS, key: key,
                                  name: n == 1 ? name : "\(name) (\(n))", kind: .temperature,
                                  value: t.hasValue ? t.celsius : nil, shownAs: "")
        }
    }

    /// The SMC keys for temperature, power, voltage, current and fans.
    static func smcSensors() -> [SensorListItem] {
        let shown = shownAs()
        return SMCReader.allKeys.compactMap { k in
            guard let kind = kind(ofKey: k.key), let value = SMCReader.double(k.key) else { return nil }
            return SensorListItem(id: "SMC \(k.key)", source: .smc, key: k.key, name: "", kind: kind, value: value,
                                  shownAs: shown[k.key] ?? "")
        }
    }

    /// A location code such as 0x54503162 as four characters: "TP1b".
    static func code(_ location: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((location >> $0) & 0xff) }
        guard bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7f }) else { return "" }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// What an SMC key measures, from its first letter. The fan keys are the speed now, the target, the minimum and
    /// the maximum of each fan. Other keys, such as the fan mode `F0Md`, are not measurements.
    static func kind(ofKey key: String) -> SensorListItem.Kind? {
        guard let first = key.first else { return nil }
        switch first {
        case "T": return .temperature
        case "P": return .power
        case "V": return .voltage
        case "I": return .current
        case "F":
            let c = Array(key)
            guard c.count == 4, c[1].isNumber, ["Ac", "Tg", "Mn", "Mx"].contains(String(c[2...])) else { return nil }
            return .fan
        default: return nil
        }
    }

    /// The rows of the app that show each SMC key.
    static func shownAs() -> [String: String] {
        var rows: [(key: String, row: String)] = []
        for group in sensorGroups {
            let name = group.key == "Pcores" ? "\(SMCReader.fastestCoreName) cores" : group.key == "CPU" ? "CPU" : group.name
            rows += SMCReader.keys(ofGroup: group.key).map { ($0, name) }
        }
        rows += (SMCReader.isAppleSilicon ? appleSiliconSensors : knownSensors).map { ($0.key, $0.name) }
        rows += PowerMeter.presentKeys.map { ($0.key, "\($0.part) power") }
        for i in 0..<SMCReader.fanCount() {
            rows += [("F\(i)Ac", "Fan \(i + 1)"), ("F\(i)Tg", "Fan \(i + 1) target")]
        }
        return combine(rows)
    }

    /// Joins the rows of each key: "CPU, hottest core, Performance cores".
    static func combine(_ rows: [(key: String, row: String)]) -> [String: String] {
        var result: [String: [String]] = [:]
        for r in rows where !(result[r.key] ?? []).contains(r.row) {
            result[r.key, default: []].append(r.row)
        }
        return result.mapValues { $0.joined(separator: ", ") }
    }
}
