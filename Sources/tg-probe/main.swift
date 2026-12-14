// Lists SMC keys on this machine with their type, size, raw bytes and, for known types, the value. Used for
// development. With an argument it lists only the keys that start with it. With -k it reads the named keys
// directly, which also finds keys that the list leaves out.
import Foundation
import SMC

guard smc_open() == 0 else { print("cannot open SMC"); exit(1) }

func show(_ key: String) {
    var v = SMCValue()
    guard smc_read(key, &v) == 0 else { print("\(key)\tmissing"); return }
    var d = 0.0
    let type = withUnsafeBytes(of: v.type) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    let hex = withUnsafeBytes(of: v.bytes) { $0.prefix(Int(v.size)).map { String(format: "%02x", $0) }.joined() }
    print("\(key)\t\(type)\t\(v.size)\t\(hex)" + (smc_value_to_double(&v, &d) ? "\t\(d)" : ""))
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "-k" {
    args.dropFirst().forEach(show)
    exit(0)
}
let n = smc_key_count()
print("keys: \(n)")
for i in 0..<n {
    var name = [CChar](repeating: 0, count: 5)
    guard smc_key_at(i, &name) == 0 else { continue }
    let key = String(cString: name)
    if args.isEmpty || key.hasPrefix(args[0]) { show(key) }
}
