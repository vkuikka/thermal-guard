import Foundation
import PortChips

/// The version of the commands of the root helper. Raise it when the helper gets a new command, so the app asks to
/// install the helper again. 2 added `ports` and `power`.
public let helperVersion = 2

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

    public init(number: Int, connected: Bool, powerConnected: Bool, macGivesPower: Bool, macIsHost: Bool,
                hasContract: Bool) {
        self.number = number
        self.connected = connected
        self.powerConnected = powerConnected
        self.macGivesPower = macGivesPower
        self.macIsHost = macIsHost
        self.hasContract = hasContract
    }

    /// One line of `tg-helper ports`.
    public var line: String {
        "port \(number) connected=\(connected ? 1 : 0) power=\(powerConnected ? 1 : 0) "
            + "gives=\(macGivesPower ? 1 : 0) host=\(macIsHost ? 1 : 0) contract=\(hasContract ? 1 : 0)"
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
            return UsbPort(number: Int(i) + 1, connected: s.plugPresent && s.connection >= 6,
                           powerConnected: s.powerConnected, macGivesPower: s.macIsSource, macIsHost: s.macIsHost,
                           hasContract: s.typeCCurrent == 3)
        }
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
            guard words.count == 7, words[0] == "port", let number = Int(words[1]) else { return nil }
            var flags: [String: Bool] = [:]
            for w in words.dropFirst(2) {
                let pair = w.split(separator: "=")
                guard pair.count == 2 else { return nil }
                flags[String(pair[0])] = pair[1] == "1"
            }
            guard let c = flags["connected"], let p = flags["power"], let g = flags["gives"], let h = flags["host"],
                  let k = flags["contract"] else { return nil }
            return UsbPort(number: number, connected: c, powerConnected: p, macGivesPower: g, macIsHost: h, hasContract: k)
        }
    }
}
