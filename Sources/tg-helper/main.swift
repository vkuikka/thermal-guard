// Root helper that writes fan settings to the SMC.
// The app runs it with `sudo -n`. Installed root-owned so a normal user cannot replace it.
//
// Usage:
//   tg-helper check            exit 0 (used to test that sudo works)
//   tg-helper auto             all fans back to system control
//   tg-helper set <fan> <rpm>  fixed speed, clamped to the fan's min and max
//   tg-helper max              all fans to max speed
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
default:
    fail("usage: tg-helper check | auto | max | set <fan> <rpm>")
}
