// Root helper that writes fan settings to the SMC.
// The app runs it with `sudo -n`. Installed root-owned so a normal user cannot replace it.
//
// Usage:
//   tg-helper check            exit 0 (used to test that sudo works)
//   tg-helper version          prints `helperVersion`. Helpers from before the USB-C ports have no such command.
//   tg-helper auto             all fans back to system control
//   tg-helper set <fan> <rpm>  fixed speed, clamped to the fan's min and max
//   tg-helper max              all fans to max speed
//   tg-helper ports            prints the state of each USB-C port, one line per port
//   tg-helper power <port> give|take
//                              asks the port to change the power direction: the Mac gives or takes power
//   tg-helper charge-limit <percent>
//                              the battery stops charging at this percent, 50 to 100 (Intel only)
import Foundation
import ThermalGuardCore

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
    exit(1)
}

func setManual(_ fan: Int, rpm: Double) {
    guard SMCReader.write(1, toKey: "F\(fan)Md") else { fail("cannot set F\(fan)Md (are you root?)") }
    guard SMCReader.write(rpm, toKey: "F\(fan)Tg") else { fail("cannot set F\(fan)Tg") }
}

let args = Array(CommandLine.arguments.dropFirst())
let fans = SMCReader.fans()

switch args.first {
case "check":
    exit(0)
case "version":
    print(helperVersion)
case "auto":
    for f in fans {
        guard SMCReader.write(0, toKey: "F\(f.index)Md") else { fail("cannot set F\(f.index)Md (are you root?)") }
    }
case "max":
    for f in fans { setManual(f.index, rpm: f.maxRPM) }
case "set":
    guard args.count == 3, let i = Int(args[1]), let rpm = Double(args[2]),
          let f = fans.first(where: { $0.index == i }) else { fail("usage: tg-helper set <fan> <rpm>") }
    setManual(i, rpm: min(max(rpm, f.minRPM), f.maxRPM))
case "ports":
    guard let ports = UsbPorts.read() else { fail("cannot read the USB-C port chips") }
    for p in ports { print(p.line) }
case "power":
    guard args.count == 3, let port = Int(args[1]), ["give", "take"].contains(args[2]) else {
        fail("usage: tg-helper power <port> give|take")
    }
    if case .refused(let reason) = UsbPorts.swap(port: port, macGivesPower: args[2] == "give") { fail(reason) }
case "charge-limit":
    guard args.count == 2, let percent = Int(args[1]) else { fail("usage: tg-helper charge-limit <percent>") }
    guard ChargeLimit.read() != nil else { fail("this Mac has no charge limit key") }
    guard SMCReader.write(Double(ChargeLimit.clamp(percent)), toKey: ChargeLimit.key) else {
        fail("cannot set \(ChargeLimit.key) (are you root?)")
    }
default:
    fail("usage: tg-helper check | auto | max | set <fan> <rpm> | ports | power <port> give|take | charge-limit <percent>")
}
