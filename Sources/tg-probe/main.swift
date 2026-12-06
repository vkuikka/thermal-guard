// Lists temperature and fan SMC keys on this machine. Used for development.
import Foundation
import SMC

guard smc_open() == 0 else { print("cannot open SMC"); exit(1) }
let n = smc_key_count()
print("keys: \(n)")
for i in 0..<n {
    var name = [CChar](repeating: 0, count: 5)
    guard smc_key_at(i, &name) == 0 else { continue }
    let key = String(cString: name)
    guard CommandLine.arguments.count < 2 || key.hasPrefix(CommandLine.arguments[1]) else { continue }
    var v = SMCValue()
    guard smc_read(key, &v) == 0 else { continue }
    var d = 0.0
    let type = withUnsafeBytes(of: v.type) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
    if smc_value_to_double(&v, &d) { print("\(key)\t\(type)\t\(d)") }
}
