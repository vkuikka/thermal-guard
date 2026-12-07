import AppKit
import ThermalGuardCore

/// Runs the root fan helper through sudo. Installs it with a one-time admin password prompt.
@MainActor
final class FanController: ObservableObject {
    nonisolated static let helperPath = "/usr/local/libexec/thermal-guard-helper"
    /// The helper calls wait for sudo. They are made on this queue and not on the main thread.
    private nonisolated static let queue = DispatchQueue(label: "fan helper", qos: .userInitiated)
    static let sudoersPath = "/etc/sudoers.d/thermal-guard"

    @Published private(set) var helperInstalled = false
    @Published var lastError: String?

    init() { refreshInstalled() }

    func refreshInstalled() {
        if Demo.isOn { helperInstalled = true; return }
        helperInstalled = FileManager.default.fileExists(atPath: Self.helperPath) && Self.run(["check"]) == nil
    }

    func auto() { runLater(["auto"]) }
    func max() { runLater(["max"]) }
    func set(fan: Int, rpm: Double) { runLater(["set", String(fan), String(Int(rpm))]) }

    /// Sets the fans to Auto and waits until it is done. Used on quit.
    func autoNow() {
        if Demo.isOn { return }
        lastError = Self.queue.sync { Self.run(["auto"]) }
    }

    private func runLater(_ args: [String]) {
        if Demo.isOn { return }
        Self.queue.async {
            let error = Self.run(args)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.lastError = error } }
        }
    }

    /// Returns an error message, or nil on success.
    private nonisolated static func run(_ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", Self.helperPath] + args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        // `waitUntilExit` handles other events of the thread while it waits. `autoNow` calls this on the main thread,
        // and a sleep notification that came during the wait called `autoNow` again, which then waited forever.
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return error.localizedDescription }
        done.wait()
        if p.terminationStatus == 0 { return nil }
        let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return msg.isEmpty ? "Could not change the fan speed" : msg.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func install() {
        if Demo.isOn { return }
        guard let src = Bundle.main.url(forResource: "tg-helper", withExtension: nil)?.path else {
            lastError = "Fan control is missing from the app. Build the app again with build.sh."; return
        }
        let user = NSUserName()
        let rule = "\(user) ALL=(root) NOPASSWD: \(Self.helperPath)"
        let script = """
        set -e
        mkdir -p /usr/local/libexec
        install -o root -g wheel -m 755 '\(src)' '\(Self.helperPath)'
        tmp=$(mktemp)
        echo '\(rule)' > "$tmp"
        visudo -cf "$tmp"
        install -o root -g wheel -m 440 "$tmp" '\(Self.sudoersPath)'
        rm -f "$tmp"
        """
        lastError = runAsAdmin(script)
        refreshInstalled()
    }

    func uninstall() {
        if Demo.isOn { return }
        autoNow()
        lastError = runAsAdmin("rm -f '\(Self.helperPath)' '\(Self.sudoersPath)'")
        refreshInstalled()
    }

    private func runAsAdmin(_ shell: String) -> String? {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")?.executeAndReturnError(&error)
        guard let error else { return nil }
        if (error[NSAppleScript.errorNumber] as? Int) == -128 { return nil }  // user pressed Cancel
        return error[NSAppleScript.errorMessage] as? String ?? "Install failed"
    }
}
