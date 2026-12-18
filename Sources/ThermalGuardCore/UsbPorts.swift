import Foundation
import PortChips

/// The version of the commands of the root helper. Raise it when the helper gets a new command, so the app asks to
/// install the helper again. 2 added `ports` and `power`. 3 added the power options to `ports`, 4 the
/// options that the device takes, 5 the contract, 6 the USB-C current. 8 added `serve`.
public let helperVersion = 8

/// The first helper version with `serve`. With an older helper the app starts the helper for each fan write.
public let helperServeVersion = 8

/// The state of one USB-C port, from its chip. Reading the chips needs root, so the app gets this from the helper.
public struct UsbPort: Equatable, Sendable {
    /// From 1. The order of the chips in the I/O Registry, not the place of the port on the Mac.
    public let number: Int
    /// A cable with a device is in the port.
    public let connected: Bool
    /// Power flows on the port.
    public let powerConnected: Bool
    /// True while the Mac gives power, false while it takes power.
    public let macGivesPower: Bool
    /// True while the Mac is the USB host.
    public let macIsHost: Bool
    /// The two sides agreed on a voltage with USB Power Delivery. A role swap needs this.
    public let hasContract: Bool
    /// The power options that the other device offers while it gives power. Empty while the Mac gives power.
    public let offers: [PowerOption]
    /// The power options that the other device takes while the Mac gives it power. Empty until the device sent them.
    public let takes: [PowerOption]
    /// The current that the side that gives power allows without USB Power Delivery, at 5 V: 0 is the USB default,
    /// 1 is 1.5 A, 2 is 3 A. 3 means a Power Delivery contract.
    public let typeCCurrent: Int
    /// The request that the side that takes power sent, and the option that it chose. 0 without a contract.
    public let contractRequest: UInt32
    public let contractOption: UInt32

    public init(number: Int, connected: Bool, powerConnected: Bool, macGivesPower: Bool, macIsHost: Bool,
                hasContract: Bool, offers: [PowerOption] = [], takes: [PowerOption] = [],
                contractRequest: UInt32 = 0, contractOption: UInt32 = 0, typeCCurrent: Int = 0) {
        self.number = number
        self.connected = connected
        self.powerConnected = powerConnected
        self.macGivesPower = macGivesPower
        self.macIsHost = macIsHost
        self.hasContract = hasContract
        self.offers = offers
        self.takes = takes
        self.contractRequest = contractRequest
        self.contractOption = contractOption
        self.typeCCurrent = typeCCurrent
    }

    /// The most power on the port: from the contract, or else from the USB-C current at 5 V. Nil for the USB default
    /// current, which depends on the USB version.
    public var maxWatts: Double? {
        if let w = contractWatts { return w }
        switch typeCCurrent {
        case 1: return 7.5
        case 2: return 15
        default: return nil
        }
    }

    /// The most power that the contract allows, in watts: the voltage of the chosen option times the current of the
    /// request. Nil without a contract, and for kinds of options that the app does not read.
    public var contractWatts: Double? {
        guard hasContract, contractRequest != 0, contractOption != 0 else { return nil }
        let option = PowerOption(raw: contractOption)
        switch option.kind {
        case .fixed:
            // Request bits 10 to 19: the current in 10 mA.
            return Double(contractOption >> 10 & 0x3FF) * 0.05 * Double(contractRequest >> 10 & 0x3FF) * 0.01
        case .programmable:
            // Request bits 9 to 19: the voltage in 20 mV. Bits 0 to 6: the current in 50 mA.
            return Double(contractRequest >> 9 & 0x7FF) * 0.02 * Double(contractRequest & 0x7F) * 0.05
        default:
            return nil
        }
    }

    /// False when the device said that it cannot swap. A USB Power Delivery device says so in the first power
    /// option that it offers or takes, and must then refuse a swap. Nil when the app does not know. A 20 W power bank
    /// and an iPhone said that they cannot swap.
    public var canSwap: Bool? {
        guard let first = (macGivesPower ? takes : offers).first, first.kind == .fixed else { return nil }
        return first.dualRole
    }

    /// One line of `tg-helper ports`.
    public var line: String {
        "port \(number) connected=\(connected ? 1 : 0) power=\(powerConnected ? 1 : 0) "
            + "gives=\(macGivesPower ? 1 : 0) host=\(macIsHost ? 1 : 0) contract=\(hasContract ? 1 : 0) "
            + "offers=" + offers.map { String(format: "%08X", $0.raw) }.joined(separator: ",")
            + " takes=" + takes.map { String(format: "%08X", $0.raw) }.joined(separator: ",")
            + String(format: " request=%08X option=%08X current=%d", contractRequest, contractOption, typeCCurrent)
    }
}

/// One power option of a USB Power Delivery device (a power data object). The layout is in the USB Power
/// Delivery specification, section 6.4.1.
public struct PowerOption: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case fixed, battery, variable, programmable }
    public let raw: UInt32

    public init(raw: UInt32) { self.raw = raw }

    public var kind: Kind {
        switch raw >> 30 {
        case 0: .fixed
        case 1: .battery
        case 2: .variable
        default: .programmable
        }
    }

    /// Only in the first option, when it is fixed: the device can swap between giving and taking power. The bit is
    /// at the same place in the options that a device offers and in those that it takes.
    public var dualRole: Bool { kind == .fixed && raw >> 29 & 1 == 1 }

    /// For example "9 V 2.22 A" or "3.3 to 11 V 2 A".
    public var text: String {
        // Up to 2 decimals, without zeros at the end: 5, 2.4, 1.67, 4.75.
        func number(_ x: Double) -> String {
            String(format: "%.2f", x).replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
        }
        let v = number, a = number
        switch kind {
        case .fixed:
            return "\(v(Double(raw >> 10 & 0x3FF) * 0.05)) V \(a(Double(raw & 0x3FF) * 0.01)) A"
        case .variable:
            return "\(v(Double(raw >> 10 & 0x3FF) * 0.05)) to \(v(Double(raw >> 20 & 0x3FF) * 0.05)) V \(a(Double(raw & 0x3FF) * 0.01)) A"
        case .battery:
            return "\(v(Double(raw >> 10 & 0x3FF) * 0.05)) to \(v(Double(raw >> 20 & 0x3FF) * 0.05)) V \(v(Double(raw & 0x3FF) * 0.25)) W"
        case .programmable:
            return "\(v(Double(raw >> 8 & 0xFF) * 0.1)) to \(v(Double(raw >> 17 & 0xFF) * 0.1)) V \(a(Double(raw & 0x7F) * 0.05)) A"
        }
    }
}

public enum UsbPorts {
    /// Reads all port chips. Nil when the Mac has no chips that the app can read, or the process is not root.
    /// On an i5-1038NG7 there are 4 chips, one for each port.
    public static func read() -> [UsbPort]? {
        let n = port_chips_count()
        guard n > 0 else { return nil }
        return (0..<n).compactMap { i in
            // Connection 6 and 7 mean a device. 4 is a cable with no device on the other end.
            var s = PortStatus()
            guard port_chip_status(Int32(i), &s) == 0 else { return nil }
            let pdos = withUnsafeBytes(of: s.sourcePdos) { Array($0.bindMemory(to: UInt32.self)) }
            let sinkPdos = withUnsafeBytes(of: s.sinkPdos) { Array($0.bindMemory(to: UInt32.self)) }
            return UsbPort(number: Int(i) + 1, connected: s.plugPresent && s.connection >= 6,
                           powerConnected: s.powerConnected, macGivesPower: s.macIsSource, macIsHost: s.macIsHost,
                           hasContract: s.typeCCurrent == 3,
                           offers: s.macIsSource ? [] : pdos.prefix(Int(s.sourcePdoCount)).map(PowerOption.init),
                           takes: s.macIsSource ? sinkPdos.prefix(Int(s.sinkPdoCount)).map(PowerOption.init) : [],
                           contractRequest: s.contractRdo, contractOption: s.contractPdo, typeCCurrent: Int(s.typeCCurrent))
        }
    }

    /// The USB-C port number that macOS uses for each port chip, by chip number. On an Intel Mac each Thunderbolt
    /// controller has two USB-C sockets and two port chips. The controller's ports have a "Socket ID", and the
    /// sockets come in the same order as the chips: on an i5-1038NG7 the first controller had sockets 2 and 1, and
    /// the AirPods case on chip 1 was on USB port HS01, whose `UsbCPortNumber` is 2. Empty when the I/O Registry has
    /// no sockets.
    public static func usbCNumbers() -> [Int: Int] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleHPM"), &it) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(it) }
        var sockets: [[Int]] = []
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            sockets.append(socketsOfController(above: s))
        }
        return chipNumbers(sockets)
    }

    /// Chip numbers count from 1 over the controllers, two chips each, in the order of `port_chips_count`.
    static func chipNumbers(_ socketsByController: [[Int]]) -> [Int: Int] {
        var map: [Int: Int] = [:]
        for (bus, sockets) in socketsByController.enumerated() where sockets.count == 2 {
            for (address, socket) in sockets.enumerated() { map[bus * 2 + address + 1] = socket }
        }
        return map
    }

    /// The Thunderbolt switch above the port chips has the ports with "Socket ID". Returns the sockets in the order
    /// of the port numbers, each socket once.
    private static func socketsOfController(above service: io_service_t) -> [Int] {
        var entry = service
        IOObjectRetain(entry)
        defer { IOObjectRelease(entry) }
        for _ in 0..<4 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { return [] }
            IOObjectRelease(entry)
            entry = parent
            guard IOObjectConformsTo(entry, "IOThunderboltSwitch") != 0 else { continue }
            var children: io_iterator_t = 0
            guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &children) == KERN_SUCCESS else { return [] }
            defer { IOObjectRelease(children) }
            var ports: [(number: Int, socket: Int)] = []
            while case let c = IOIteratorNext(children), c != 0 {
                defer { IOObjectRelease(c) }
                func prop(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(c, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
                guard let socket = (prop("Socket ID") as? String).flatMap({ Int($0) }),
                      let number = (prop("Port Number") as? NSNumber)?.intValue else { continue }
                ports.append((number, socket))
            }
            var seen: [Int] = []
            for p in ports.sorted(by: { $0.number < $1.number }) where !seen.contains(p.socket) { seen.append(p.socket) }
            return seen
        }
        return []
    }

    /// The port that charges the Mac. The Mac takes power from one charger at a time, the one with the most power,
    /// and macOS tells its power (`chargerWatts`). With more ports that give power, the one whose most power is the
    /// nearest to it. Nil when no port gives power to the Mac.
    public static func chargingPort(_ ports: [UsbPort], chargerWatts: Int?) -> Int? {
        let chargers = ports.filter { $0.connected && $0.powerConnected && !$0.macGivesPower }
        if chargers.count <= 1 { return chargers.first?.number }
        guard let target = chargerWatts.map(Double.init) else { return nil }
        return chargers.min { abs(($0.maxWatts ?? 0) - target) < abs(($1.maxWatts ?? 0) - target) }?.number
    }

    public enum SwapResult: Equatable, Sendable {
        case done
        /// The chip or the other device refused, or the role did not change within the time.
        case refused(String)
    }

    /// Asks the chip of `port` to change the power direction, and waits up to 3 s for the new role.
    public static func swap(port number: Int, macGivesPower: Bool) -> SwapResult {
        guard let port = read()?.first(where: { $0.number == number }) else { return .refused("No port \(number).") }
        guard port.connected, port.hasContract else {
            return .refused("Port \(number) has no device that agreed on power with USB Power Delivery.")
        }
        if port.macGivesPower == macGivesPower { return .done }
        if port.canSwap == false { return .refused("The device on port \(number) says that it cannot swap.") }
        let code = port_chip_swap_power(Int32(number - 1), macGivesPower)
        guard code >= 0 else { return .refused("The port chip did not take the command.") }
        guard code == 0 else { return .refused("The device refused to change the direction (code \(code)).") }
        for _ in 0..<30 {
            if let now = read()?.first(where: { $0.number == number }), now.macGivesPower == macGivesPower {
                return .done
            }
            usleep(100_000)
        }
        return .refused("The direction did not change.")
    }

    /// Reads the output of `tg-helper ports`. Lines that are not ports are left out.
    public static func parse(_ output: String) -> [UsbPort] {
        output.split(separator: "\n").compactMap { line in
            let words = line.split(separator: " ")
            guard words.count >= 7, words[0] == "port", let number = Int(words[1]) else { return nil }
            var values: [String: String] = [:]
            for w in words.dropFirst(2) {
                let pair = w.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2 else { return nil }
                values[String(pair[0])] = String(pair[1])
            }
            func flag(_ key: String) -> Bool? { values[key].map { $0 == "1" } }
            guard let c = flag("connected"), let p = flag("power"), let g = flag("gives"), let h = flag("host"),
                  let k = flag("contract") else { return nil }
            func options(_ key: String) -> [PowerOption] {
                (values[key] ?? "").split(separator: ",").compactMap { UInt32($0, radix: 16) }.map(PowerOption.init)
            }
            return UsbPort(number: number, connected: c, powerConnected: p, macGivesPower: g, macIsHost: h, hasContract: k,
                           offers: options("offers"), takes: options("takes"),
                           contractRequest: values["request"].flatMap { UInt32($0, radix: 16) } ?? 0,
                           contractOption: values["option"].flatMap { UInt32($0, radix: 16) } ?? 0,
                           typeCCurrent: values["current"].flatMap { Int($0) } ?? 0)
        }
    }
}
