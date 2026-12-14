import AppKit
import ThermalGuardCore

/// `ThermalGuard --test-banner <folder>` checks the alert banner at the top of the popover. It changes the simulated
/// CPU temperature, opens and closes the popover and switches tabs. At each step it saves an image of the popover to
/// the folder and prints the heights of the popover and its parts. Then it quits.
@MainActor
enum BannerTest {
    static let isOn = CommandLine.arguments.contains("--test-banner")

    private enum Step {
        case cpu(Double), pressure(ThermalPressure?), open, openShot(String), close, tab(WindowTab), wait(Double), shot(String)
    }

    static func start(monitor: Monitor, item: MenuBarItem) {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--test-banner"), i + 1 < a.count else { return }
        let folder = URL(fileURLWithPath: a[i + 1])
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The level changes after 5 s above a limit, so each change waits 7 s.
        let hold = 7.0
        var steps: [Step] = [.cpu(50), .wait(4)]
        for tab in (ProcessInfo.processInfo.environment["BANNER_TABS"].map { $0.split(separator: ",").compactMap { WindowTab(rawValue: String($0)) } } ?? WindowTab.allCases) {
            let t = tab.rawValue
            steps += [
                .tab(tab), .open, .wait(1.5), .shot("\(t)-01-normal-open"),
                .cpu(93), .wait(hold), .shot("\(t)-02-warning-appears-while-open"),
                .cpu(99), .wait(hold), .shot("\(t)-03-critical-while-open"),
                .cpu(50), .wait(3), .shot("\(t)-04-normal-again-while-open"),
                .close, .cpu(93), .wait(hold), .open, .wait(0.05), .shot("\(t)-05-warning-came-while-closed-0.05s"),
                .wait(1.5), .shot("\(t)-06-warning-came-while-closed-1.5s"),
                .close, .cpu(50), .wait(3), .open, .wait(0.05), .shot("\(t)-07-warning-ended-while-closed-0.05s"),
                .wait(1.5), .shot("\(t)-08-warning-ended-while-closed-1.5s"),
                .close, .cpu(99), .wait(hold + 2), .shot("\(t)-09c-critical-opened-popover-2s"),
                .tab(tab == .status ? .sensors : .status), .wait(1.5), .shot("\(t)-10-critical-other-tab"),
                .tab(tab), .wait(1.5), .shot("\(t)-11-critical-back"),
                .close, .cpu(50), .wait(3),
            ]
            // The macOS heat level has no wait, so the banner can come and go on each reading.
            steps += [.open, .wait(1)]
            for i in 1...6 {
                steps += [.pressure(i % 2 == 1 ? .heavy : nil), .wait(0.6), .shot("\(t)-12-heat-level-change-\(i)"), .wait(0.6)]
            }
            steps += [.pressure(nil), .close, .wait(2)]
            for i in 1...3 {
                steps += [.pressure(.heavy), .wait(1.2), .open, .wait(0.4), .shot("\(t)-13-heat-open-\(i)"),
                          .pressure(nil), .wait(1.2), .shot("\(t)-13-heat-gone-\(i)"), .close, .wait(1)]
            }
        }
        // Critical opens the popover. Images right after that.
        NotificationCenter.default.addObserver(forName: .criticalHeat, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let t = monitor.tab.rawValue
                for (i, d) in [0.0, 0.05, 0.3].enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                        shot("\(t)-09\(["a", "b", "c0"][i])-critical-opened-popover-\(d)s", monitor: monitor, item: item, folder: folder)
                    }
                }
            }
        }
        // BANNER_PLAIN_OPEN=1 opens each tab without an alert, with images right after the open.
        if ProcessInfo.processInfo.environment["BANNER_PLAIN_OPEN"] != nil {
            steps = [.cpu(50), .wait(4)]
            for tab in WindowTab.allCases {
                for i in 1...3 { steps += [.tab(tab), .wait(2), .openShot("\(tab.rawValue)-plain-\(i)"), .close] }
            }
            steps += [.cpu(93), .wait(hold)]
            for tab in WindowTab.allCases {
                for i in 1...3 { steps += [.tab(tab), .wait(2), .openShot("\(tab.rawValue)-warning-\(i)"), .close] }
            }
        }
        // BANNER_ONLY_CRITICAL=1 repeats only the popover that Critical opens.
        if ProcessInfo.processInfo.environment["BANNER_ONLY_CRITICAL"] != nil {
            steps = [.cpu(50), .wait(4)]
            let tabs = ProcessInfo.processInfo.environment["BANNER_TABS"].map {
                $0.split(separator: ",").compactMap { WindowTab(rawValue: String($0)) }
            } ?? WindowTab.allCases
            for tab in tabs {
                for _ in 1...4 { steps += [.tab(tab), .cpu(99), .wait(hold + 1), .shot("\(tab.rawValue)-09d-1s"), .close, .cpu(50), .wait(3)] }
            }
        }
        run(steps[...], monitor: monitor, item: item, folder: folder)
    }

    private static func run(_ steps: ArraySlice<Step>, monitor: Monitor, item: MenuBarItem, folder: URL) {
        guard let step = steps.first else { print("done"); fflush(stdout); NSApp.terminate(nil); return }
        var delay = 0.3
        switch step {
        case .cpu(let c): monitor.simulatedCPU = c
        case .pressure(let p): monitor.simulatedPressure = p
        case .open: item.show()
        case .openShot(let name):
            item.show()
            for d in [0.0, 0.05, 0.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + d) { shot("\(name)-\(d)s", monitor: monitor, item: item, folder: folder) }
            }
            delay = 1
        case .close: item.close()
        case .tab(let t): monitor.tab = t
        case .wait(let s): delay = s
        case .shot(let name): shot(name, monitor: monitor, item: item, folder: folder)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            run(steps.dropFirst(), monitor: monitor, item: item, folder: folder)
        }
    }

    /// Saves the popover as it is on screen and prints the frames of its parts.
    private static func shot(_ name: String, monitor: Monitor, item: MenuBarItem, folder: URL) {
        guard let window = item.popoverWindow, let frameView = window.contentView?.superview else {
            print("\(name): popover not open"); fflush(stdout); return
        }
        // The image of the screen, with the popover's real background. An image from `cacheDisplay` had no background.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l", String(window.windowNumber), folder.appendingPathComponent(name + ".png").path]
        try? p.run()
        _ = frameView
        var parts: [String] = []
        if let root = window.contentViewController?.view {
            for v in root.subviews { parts.append("\(type(of: v)) y=\(Int(v.frame.minY)) h=\(Int(v.frame.height))") }
            for v in root.subviews.flatMap(\.subviews) where !v.isHidden {
                parts.append("  page \(type(of: v)) y=\(Int(v.frame.minY)) h=\(Int(v.frame.height))")
            }
        }
        print("\(name): level=\(monitor.level) window h=\(Int(window.frame.height)) content h=\(Int(window.contentView?.frame.height ?? 0)) " + parts.joined(separator: ", "))
        fflush(stdout)
    }
}
