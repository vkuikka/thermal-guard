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
//   tg-helper serve            reads `auto`, `max` and `set <fan> <rpm>` commands, one per line, until its input ends.
//                              For each command it prints one line: `ok`, or `error ` and the message. The app keeps
//                              this helper open. It then does not start sudo and the helper for each fan write. Each
//                              start cost about 2.5 ms of CPU, about 50 times a minute in Curve mode.
import Foundation
import ThermalGuardCore

struct Failure: Error {
    let message: String
}

func setManual(_ fan: Int, rpm: Double) throws {
    guard SMCReader.write(1, toKey: "F\(fan)Md") else { throw Failure(message: "cannot set F\(fan)Md (are you root?)") }
    guard SMCReader.write(rpm, toKey: "F\(fan)Tg") else { throw Failure(message: "cannot set F\(fan)Tg") }
}

let fans = SMCReader.fans()

/// The fan commands. `serve` accepts only these.
func fanCommand(_ args: [String]) throws {
    switch args.first {
    case "auto":
        for f in fans {
            guard SMCReader.write(0, toKey: "F\(f.index)Md") else { throw Failure(message: "cannot set F\(f.index)Md (are you root?)") }
        }
    case "max":
        for f in fans { try setManual(f.index, rpm: f.maxRPM) }
    case "set":
        guard args.count == 3, let i = Int(args[1]), let rpm = Double(args[2]),
              let f = fans.first(where: { $0.index == i }) else { throw Failure(message: "usage: tg-helper set <fan> <rpm>") }
        try setManual(i, rpm: min(max(rpm, f.minRPM), f.maxRPM))
    default:
        throw Failure(message: "usage: auto | max | set <fan> <rpm>")
    }
}

func command(_ args: [String]) throws {
    switch args.first {
    case "check":
        break
    case "version":
        print(helperVersion)
    case "auto", "max", "set":
        try fanCommand(args)
    case "ports":
        guard let ports = UsbPorts.read() else { throw Failure(message: "cannot read the USB-C port chips") }
        for p in ports { print(p.line) }
    case "power":
        guard args.count == 3, let port = Int(args[1]), ["give", "take"].contains(args[2]) else {
            throw Failure(message: "usage: tg-helper power <port> give|take")
        }
        if case .refused(let reason) = UsbPorts.swap(port: port, macGivesPower: args[2] == "give") { throw Failure(message: reason) }
    case "charge-limit":
        guard args.count == 2, let percent = Int(args[1]) else { throw Failure(message: "usage: tg-helper charge-limit <percent>") }
        guard ChargeLimit.read() != nil else { throw Failure(message: "this Mac has no charge limit key") }
        guard SMCReader.write(Double(ChargeLimit.clamp(percent)), toKey: ChargeLimit.key) else {
            throw Failure(message: "cannot set \(ChargeLimit.key) (are you root?)")
        }
    case "serve":
        while let line = readLine() {
            do {
                try fanCommand(line.split(separator: " ").map(String.init))
                print("ok")
            } catch let f as Failure {
                print("error " + f.message)
            }
            fflush(stdout)
        }
    default:
        throw Failure(message: "usage: tg-helper check | version | auto | max | set <fan> <rpm> | ports | power <port> give|take | charge-limit <percent> | serve")
    }
}

do {
    try command(Array(CommandLine.arguments.dropFirst()))
} catch let f as Failure {
    FileHandle.standardError.write((f.message + "\n").data(using: .utf8)!)
    exit(1)
}
