import AppKit
import ThermalGuardCore

/// Runs the root fan helper through sudo. Installs it with a one-time admin password prompt.
@MainActor
final class FanController: ObservableObject {
    nonisolated static let helperPath = "/usr/local/libexec/thermal-guard-helper"
    /// The helper calls wait for sudo. They are made on this queue and not on the main thread.
    private nonisolated static let queue = DispatchQueue(label: "fan helper", qos: .userInitiated)
    /// The helper kept open for the fan commands. Used only on `queue`.
    private nonisolated static let session = HelperSession(executable: "/usr/bin/sudo", arguments: ["-n", helperPath, "serve"])
    static let sudoersPath = "/etc/sudoers.d/thermal-guard"

    @Published private(set) var helperInstalled = false
    /// True when the installed helper is older than the one in the app. The fans still work with it, the USB-C
    /// ports do not.
    @Published private(set) var helperOutdated = false
    @Published var lastError: String?

    init() { refreshInstalled() }

    func refreshInstalled() {
        if Demo.isOn { helperInstalled = true; return }
        helperInstalled = FileManager.default.fileExists(atPath: Self.helperPath) && Self.run(["check"]) == nil
        let version = installedVersion()
        helperOutdated = helperInstalled && version < helperVersion
        let serves = helperInstalled && version >= helperServeVersion
        Self.queue.async { Self.session.setOn(serves) }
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
            // In Curve mode this runs on almost every reading. Setting the same value again would still send a change, and
            // every page of the popover, also the hidden ones, would draw again. This cost about 3.5% of one core.
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.lastError != error { self.lastError = error } } }
        }
    }

    /// Returns an error message, or nil on success. Fan commands go to the open helper when the installed helper has
    /// `serve`. Other commands, and fan commands with an older helper, start the helper once. Call it on `queue`.
    private nonisolated static func run(_ args: [String]) -> String? {
        if ["auto", "max", "set"].contains(args.first ?? "") {
            switch session.send(args) {
            case .done: return nil
            case .failed(let error): return error.isEmpty ? "Could not change the fan speed" : error
            case .notSent: break
            }
        }
        let result = runHelper(args)
        guard let error = result.error else { return nil }
        return error.isEmpty ? "Could not change the fan speed" : error
    }

    /// Runs the helper with sudo. Returns what it printed, and an error message when it failed. The message is empty
    /// when the helper printed none. Blocks until the helper ends, so call it on a background queue.
    nonisolated static func runHelper(_ args: [String]) -> (output: String, error: String?) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", Self.helperPath] + args
        let out = Pipe(), err = Pipe()
        p.standardError = err
        p.standardOutput = out
        // `waitUntilExit` handles other events of the thread while it waits. `autoNow` calls this on the main thread,
        // and a sleep notification that came during the wait called `autoNow` again, which then waited forever.
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return ("", error.localizedDescription) }
        let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        done.wait()
        if p.terminationStatus == 0 { return (output, nil) }
        let msg = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (output, msg.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The command version of the installed helper. 0 for a helper from before the `version` command, or when it
    /// does not run. After an update that added commands, installing again replaces the helper.
    private func installedVersion() -> Int {
        guard helperInstalled, !Demo.isOn else { return 0 }
        let r = Self.runHelper(["version"])
        return r.error != nil ? 0 : Int(r.output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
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
