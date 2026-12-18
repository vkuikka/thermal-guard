import Foundation

/// Asks Claude Code, the `claude` command, what a process is. It uses the login of Claude Code on this Mac.
/// Nothing is sent until the user clicks the button of a process.
public enum ClaudeCLI {
    /// Places where the installers of Claude Code put `claude`. An app opened from the Finder does not get the PATH of
    /// the shell. So the app looks in these places.
    public static func candidates(home: String = NSHomeDirectory()) -> [String] {
        ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    }

    public static func find(home: String = NSHomeDirectory()) -> String? {
        candidates(home: home).first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// True when `claude auth status` says that Claude Code is logged in.
    public static func isLoggedIn(claude: String) -> Bool {
        guard let out = try? run(claude, ["auth", "status"], timeout: 10).output else { return false }
        return parseLoggedIn(out)
    }

    static func parseLoggedIn(_ json: String) -> Bool {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return obj["loggedIn"] as? Bool == true
    }

    public static func prompt(name: String, path: String?) -> String {
        let where_ = path.map { " (\($0))" } ?? ""
        return """
            macOS process or app "\(name)"\(where_). Answer in exactly this format, each line at most 12 words, no Markdown:
            PURPOSE: what it does
            OWNER: the app or part of macOS it belongs to
            DISABLING: how to stop it for good if the user does not need it (the setting path), or why it cannot be stopped
            FIX: a step when it uses a lot of CPU for a long time (1 to 3 FIX lines)
            """
    }

    /// This is the answer of Claude in parts. The app shows each part under its own label.
    public struct Answer: Equatable, Sendable, Codable {
        public var purpose = ""
        /// The app or the part of macOS that the process belongs to.
        public var owner = ""
        /// How to stop the process for good when the user does not need it, or why that is not possible.
        public var disabling = ""
        /// Steps for when the process uses a lot of CPU for a long time.
        public var fixes: [String] = []

        public init(purpose: String = "", owner: String = "", disabling: String = "", fixes: [String] = []) {
            self.purpose = purpose
            self.owner = owner
            self.disabling = disabling
            self.fixes = fixes
        }
    }

    /// This is the answer for Thermal Guard. It is written in the app and needs no question to Claude.
    public static let thermalGuard = Answer(
        purpose: "Shows the CPU temperature, sets the fans and warns before the Mac gets too hot.",
        owner: "Thermal Guard, this app.",
        disabling: "Click the power button at the top right of the popover. To keep it off, turn off Open at login in Settings.",
        fixes: ["Close the popover. It draws the charts while it is open.", "Quit Thermal Guard and open it again."])

    /// Reads the lines of the format in `prompt`. An answer in another format is kept whole as `purpose`.
    public static func parse(_ text: String) -> Answer {
        var a = Answer()
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " *"))
            switch parts[0].trimmingCharacters(in: CharacterSet(charactersIn: " *-")).uppercased() {
            case "PURPOSE": a.purpose = value
            case "OWNER": a.owner = value
            case "DISABLING": a.disabling = value
            case "FIX": a.fixes.append(value)
            default: break
            }
        }
        if a == Answer() { a.purpose = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return a
    }

    /// Replaces the long system prompt of Claude Code, which is for coding.
    static let systemPrompt = "You explain macOS processes to Mac users. Be short and exact."

    public struct Failure: Error, Equatable {
        public let message: String
    }

    /// Asks Claude with the small fast model. The arguments turn off what Claude Code does not need here: tools,
    /// MCP servers, slash commands, settings and the saved session. Claude Code then starts in about 2 s in place of
    /// 4 s. Low effort stops the long thinking before the answer. The model then takes about 1.5 s in place of 5 s.
    public static func explain(name: String, path: String?, claude: String, timeout: TimeInterval = 90) -> Result<Answer, Failure> {
        let args = ["-p", "--model", "haiku", "--effort", "low", "--tools", "", "--strict-mcp-config", "--disable-slash-commands",
                    "--setting-sources", "", "--no-session-persistence", "--system-prompt", systemPrompt,
                    prompt(name: name, path: path)]
        do {
            let r = try run(claude, args, timeout: timeout)
            let text = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
            if r.timedOut { return .failure(Failure(message: "Claude did not answer in \(Int(timeout.rounded(.up))) s.")) }
            if r.status != 0 || text.isEmpty {
                let detail = (text.isEmpty ? r.error : text).trimmingCharacters(in: .whitespacesAndNewlines)
                return .failure(Failure(message: detail.isEmpty ? "Claude Code stopped with code \(r.status)." : detail))
            }
            return .success(parse(text))
        } catch {
            return .failure(Failure(message: "Could not start Claude Code: \(error.localizedDescription)"))
        }
    }

    struct Output {
        let output: String
        let error: String
        let status: Int32
        let timedOut: Bool
    }

    /// Runs the command in the temporary folder, so Claude Code reads no project files.
    static func run(_ path: String, _ args: [String], timeout: TimeInterval) throws -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        try p.run()
        var timedOut = false
        let timer = DispatchWorkItem { if p.isRunning { timedOut = true; p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        // Reads stderr on another thread. A full stderr pipe would otherwise stop the process.
        var errData = Data()
        let errDone = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); errDone.signal() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        errDone.wait()
        p.waitUntilExit()
        timer.cancel()
        return Output(output: String(decoding: data, as: UTF8.self), error: String(decoding: errData, as: UTF8.self),
                      status: p.terminationStatus, timedOut: timedOut)
    }
}
