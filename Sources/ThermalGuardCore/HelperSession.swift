import Foundation

/// The helper in `serve` mode, kept open. It gets one fan command per line and answers with one line. Without it, each
/// fan write started sudo and the helper, about 50 times a minute in Curve mode. Call it from one queue only.
public final class HelperSession: @unchecked Sendable {
    private let executable: String
    private let arguments: [String]

    public enum Result: Equatable {
        case done
        case failed(String)
        /// The installed helper has no `serve`, or the open helper did not work. The caller starts the helper for this
        /// one command.
        case notSent
    }

    /// True when the installed helper has `serve`.
    private var isOn = false
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()

    /// `arguments` start the helper in `serve` mode, for example `sudo -n <helper> serve`.
    public init(executable: String, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
        // A write to a helper that ended would otherwise end the app.
        signal(SIGPIPE, SIG_IGN)
    }

    /// Called after each check of the installed helper. The helper starts at the next fan command.
    public func setOn(_ on: Bool) {
        stop()
        isOn = on
    }

    public func send(_ args: [String]) -> Result {
        guard isOn else { return .notSent }
        // A second try starts a new helper, for example after the old one ended.
        for _ in 0..<2 {
            if process?.isRunning != true { start() }
            guard let input, let output else { break }
            guard (try? input.write(contentsOf: Data((args.joined(separator: " ") + "\n").utf8))) != nil,
                  let line = readLine(output) else {
                stop()
                continue
            }
            if line == "ok" { return .done }
            return .failed(line.hasPrefix("error ") ? String(line.dropFirst(6)) : line)
        }
        // The open helper does not work. Until the next check, each command starts the helper, as before `serve`.
        stop()
        isOn = false
        return .notSent
    }

    private func start() {
        stop()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        process = p
        input = inPipe.fileHandleForWriting
        output = outPipe.fileHandleForReading
        buffer = Data()
    }

    private func stop() {
        try? input?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil
        input = nil
        output = nil
    }

    /// Reads up to the next newline. Nil when the helper ended.
    private func readLine(_ h: FileHandle) -> String? {
        while true {
            if let i = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<i], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...i)
                return line
            }
            let data = h.availableData
            if data.isEmpty { return nil }
            buffer.append(data)
        }
    }
}
