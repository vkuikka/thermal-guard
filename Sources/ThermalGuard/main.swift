import AppKit
import SwiftUI
import ThermalGuardCore

// `ThermalGuard --write-icon <path> <size> <text> [<level 0-2>]` writes the dock icon to a PNG and exits.
let cliArgs = CommandLine.arguments
if cliArgs.count >= 5, cliArgs[1] == "--write-icon" {
    MainActor.assumeIsolated {
        let level = cliArgs.count >= 6 ? AlertLevel(rawValue: Int(cliArgs[5]) ?? 0) ?? .normal : .normal
        DockIcon.writePNG(to: cliArgs[2], size: Int(cliArgs[3]) ?? 512, text: cliArgs[4], level: level)
    }
    exit(0)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let monitor = Monitor()
    var menuBarItem: MenuBarItem!
    var dummies: [NSStatusItem] = []
    let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)

    func applicationDidFinishLaunching(_ note: Notification) {
        // `--test-hidden-item` fills the menu bar first. macOS then hides the item of the app. The test opens the popover,
        // removes the other items and prints where the popover points.
        if CommandLine.arguments.contains("--test-hidden-item") {
            for i in 0..<25 { let d = NSStatusBar.system.statusItem(withLength: 60); d.button?.title = "dummy\(i)"; dummies.append(d) }
        }
        menuBarItem = MenuBarItem(monitor: monitor)
        NotificationCenter.default.addObserver(forName: .criticalHeat, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuBarItem.show() }
        }
        monitor.isPopoverShown = { [weak self] in self?.menuBarItem.isPopoverShown ?? false }
        monitor.onTick = { [weak self] in self?.menuBarItem.update() }
        monitor.applyShowInDock()
        monitor.applyMusicBlocker()
        monitor.start()
        // `kill` and `pkill` send SIGTERM. The app then quits normally and sets the fans to Auto.
        signal(SIGTERM, SIG_IGN)
        termSource.setEventHandler { NSApp.terminate(nil) }
        termSource.resume()
        let a = CommandLine.arguments
        if a.contains("--tab") || a.contains("--simulate-cpu") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.menuBarItem.show() }
        }
        // Makes the tab pages after launch, so the first open of each tab does not wait.
        if !a.contains("--no-prebuild") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.menuBarItem.makeAllPages() } }
        // `ThermalGuard --open-later Sensors` opens the popover 5 s after launch, when the pages are made.
        // Then it opens the Sensors tab. Used to check the first open of each tab.
        if let i = a.firstIndex(of: "--open-later"), i + 1 < a.count, let tab = WindowTab(rawValue: a[i + 1]) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.menuBarItem.show() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.monitor.tab = tab }
        }
        if BannerTest.isOn { BannerTest.start(monitor: monitor, item: menuBarItem) }
        if a.contains("--test-hidden-item") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.menuBarItem.show() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                self.menuBarItem.logFrames("hidden")
                self.dummies.forEach { NSStatusBar.system.removeStatusItem($0) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.menuBarItem.logFrames("item back"); exit(0) }
        }
        // `--ask-claude` asks Claude about the top app on the Apps page and keeps the app open. Used for screenshots.
        // `--ask-claude-siri` asks about the Siri process and prints the time until the answer.
        if a.contains("--ask-claude") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                guard a.contains("--ask-claude-siri") else { self.monitor.topApps.first.map { self.monitor.explain($0) }; return }
                let start = Date()
                self.monitor.explain(AppUsage(name: "assistantd", appPath: nil, percent: 0,
                                              path: "/System/Library/PrivateFrameworks/AssistantServices.framework/assistantd"))
                var printed: Set<String> = []
                @MainActor func wait() {
                    for e in self.monitor.explanations where (e.answer != nil || e.error != nil) && !printed.contains(e.name) {
                        printed.insert(e.name)
                        print(String(format: "%@ answered after %.1f s", e.name, -start.timeIntervalSinceNow))
                    }
                    if self.monitor.explanations.contains(where: { $0.answer == nil && $0.error == nil }) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { MainActor.assumeIsolated { wait() } }
                    } else { fflush(stdout) }
                }
                wait()
            }
            // `--ask-claude-close` then closes the popover 16 s after launch and prints the number of answers before and after.
            if a.contains("--ask-claude-close") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 16) {
                    let before = self.monitor.explanations.filter { $0.answer != nil }.count
                    self.menuBarItem.close()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        print("answers before close \(before), after close \(self.monitor.explanations.count)")
                        fflush(stdout); exit(0)
                    }
                }
            }
        }
        if a.contains("--bench-tabs") { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.menuBarItem.benchTabs() } }
        // `ThermalGuard --test-alert` plays the warning alert 2 s after launch. Used to check the blink.
        if a.contains("--test-alert") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.monitor.testAlert() }
        }
        // `ThermalGuard --test-sleep` acts as if the Mac goes to sleep 6 s after launch and wakes 14 s after launch.
        // Used to check the fans.
        if a.contains("--test-sleep") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.monitor.simulateLid(closed: true); self.monitor.willSleep() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { self.monitor.simulateLid(closed: false); self.monitor.didWake() }
        }
        // `ThermalGuard --test-lid` does the same with the lid.
        // `ThermalGuard --test-lost-wake` acts as a sleep after which macOS sends no wake notification.
        if a.contains("--test-lost-wake") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.monitor.simulateLid(closed: true); self.monitor.willSleep() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { self.monitor.simulateLid(closed: false) }
        }
        // `ThermalGuard --test-lid-sleep` posts the sleep notification while the lid message is handled, as macOS
        // does on a real lid close, and opens the lid 14 s after launch.
        if a.contains("--test-lid-sleep") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                RunLoop.main.perform { MainActor.assumeIsolated { self.monitor.willSleep() } }
                self.monitor.simulateLid(closed: true)
                self.monitor.lidChanged(closed: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { self.monitor.simulateLid(closed: false) }
        }
        // `ThermalGuard --test-lock` acts as if the screen locks 6 s after launch and unlocks 14 s after launch.
        if a.contains("--test-lock") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.monitor.simulateLock(true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { self.monitor.simulateLock(false) }
        }
        if a.contains("--test-lid") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.monitor.simulateLid(closed: true); self.monitor.lidChanged(closed: true) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { self.monitor.simulateLid(closed: false); self.monitor.lidChanged(closed: false) }
        }
        // `ThermalGuard --stress-test` starts the stress test 3 s after launch. Used to record it.
        if a.contains("--stress-test") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.monitor.startStressTest() }
        }
        // `ThermalGuard --all-sensors` opens the All Sensors window, as Option-clicking the menu bar icon does.
        if a.contains("--all-sensors") { AllSensorsWindow.shared.show() }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        menuBarItem.show()
        return true
    }

    func applicationWillTerminate(_ note: Notification) { monitor.restoreFans() }

    func applicationDockMenu(_ app: NSApplication) -> NSMenu? {
        readingsMenu(monitor: monitor, target: menuBarItem)
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)

// Minimal main menu so Cmd-Q and Cmd-W work.
let mainMenu = NSMenu()
let appItem = NSMenuItem()
mainMenu.addItem(appItem)
let appMenu = NSMenu()
appMenu.addItem(withTitle: "Quit Thermal Guard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
appItem.submenu = appMenu
let fileItem = NSMenuItem()
mainMenu.addItem(fileItem)
let fileMenu = NSMenu(title: "File")
fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
fileItem.submenu = fileMenu
app.mainMenu = mainMenu

app.run()
