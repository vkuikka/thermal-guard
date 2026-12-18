import Foundation

/// Holds the CPU use of one app. It adds up all processes of the app, for example Chrome and its helpers.
public struct AppUsage: Identifiable, Equatable, Sendable {
    public let name: String
    /// Path of the .app bundle, or nil for a process that is not part of an app.
    public let appPath: String?
    /// Share of the whole CPU in percent. 100 means that every core is fully busy.
    public let percent: Double
    /// This is the path of the program of the busiest process. For an app, this is the path of the .app bundle.
    public let path: String
    public var id: String { appPath ?? name }

    public init(name: String, appPath: String?, percent: Double, path: String? = nil) {
        self.name = name
        self.appPath = appPath
        self.percent = percent
        self.path = path ?? appPath ?? name
    }
}

public enum ProcessList {
    /// Names for system processes that do not explain themselves.
    static let knownNames: [String: String] = [
        "WindowServer": "WindowServer (screen drawing)",
        "kernel_task": "kernel_task (macOS kernel)",
        "mds_stores": "Spotlight indexing",
        "mds": "Spotlight indexing",
        "mdworker_shared": "Spotlight indexing",
    ]

    /// Runs `ps`. It can read every process because it runs as root. One call takes about 70 ms.
    public static func sample(limit: Int = 8) -> [AppUsage] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "%cpu=,pid=,comm="]
        // With a language such as Finnish, `ps` writes "1,5" in place of "1.5", and parse() reads no numbers.
        p.environment = ["LC_ALL": "C"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self), cpuCount: ProcessInfo.processInfo.activeProcessorCount,
                     limit: limit, describe: scriptDescription)
    }

    /// Interpreters that run a script. The list shows the script. The name "python" alone does not say which program it is.
    static let interpreters: Set<String> = ["python", "python3", "Python", "node", "ruby", "perl", "java", "bun", "deno"]

    /// Parses `ps -axo %cpu=,pid=,comm=` output. In that output, 100 means one fully busy core.
    /// `describe` returns what an interpreter process runs, for example "uvicorn (plottery_app)".
    public static func parse(_ text: String, cpuCount: Int, limit: Int,
                             describe: (Int32) -> String? = { _ in nil }) -> [AppUsage] {
        var totals: [String: (name: String, appPath: String?, percent: Double, path: String, top: Double)] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, let cpu = Double(fields[0]), cpu > 0, let pid = Int32(fields[1]) else { continue }
            let path = String(fields[2])
            var (name, appPath) = appName(forPath: path)
            if appPath == nil, interpreters.contains(name), let script = describe(pid) { name += ": " + script }
            let key = appPath ?? name
            totals[key, default: (name, appPath, 0, path, 0)].percent += cpu / Double(max(cpuCount, 1))
            if cpu > totals[key]!.top { totals[key]!.path = appPath ?? path; totals[key]!.top = cpu }
        }
        return totals.values
            .map { AppUsage(name: $0.name, appPath: $0.appPath, percent: $0.percent, path: $0.path) }
            .filter { $0.percent >= 0.5 }  // shown as 0%
            .sorted { $0.percent > $1.percent }
            .prefix(limit)
            .map { $0 }
    }

    /// The outermost .app bundle in the path, so that helper processes count for their app.
    public static func appName(forPath path: String) -> (name: String, appPath: String?) {
        var from = path.startIndex
        while let r = path.range(of: ".app", range: from..<path.endIndex) {
            if r.upperBound == path.endIndex || path[r.upperBound] == "/" {
                let appPath = String(path[..<r.upperBound])
                let name = String((appPath as NSString).lastPathComponent.dropLast(4))
                return (name, appPath)
            }
            from = r.upperBound
        }
        let base = (path as NSString).lastPathComponent
        return (knownNames[base] ?? base, nil)
    }

    /// Returns the module or script of an interpreter process, and its working folder.
    /// Works for processes of the current user. Returns nil for others.
    public static func scriptDescription(pid: Int32) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
        // Layout: argc (Int32), executable path, padding zeros, then argc zero-terminated arguments.
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size, buf[i] != 0 { i += 1 }
        while i < size, buf[i] == 0 { i += 1 }
        var args: [String] = []
        while i < size, args.count < argc {
            let start = i
            while i < size, buf[i] != 0 { i += 1 }
            args.append(String(decoding: buf[start..<i], as: UTF8.self))
            i += 1
        }
        guard let script = scriptName(args: args) else { return nil }
        var vnode = proc_vnodepathinfo()
        let n = proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnode, Int32(MemoryLayout<proc_vnodepathinfo>.size))
        guard n > 0 else { return script }
        let cwd = withUnsafeBytes(of: vnode.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let folder = (cwd as NSString).lastPathComponent
        return folder.isEmpty || folder == "/" ? script : "\(script) (\(folder))"
    }

    /// The module after `-m`, or else the first argument that is not an option.
    static func scriptName(args: [String]) -> String? {
        let rest = args.dropFirst()
        if let m = rest.firstIndex(of: "-m"), m + 1 < args.endIndex { return args[m + 1] }
        return rest.first { !$0.hasPrefix("-") }.map { ($0 as NSString).lastPathComponent }
    }
}
