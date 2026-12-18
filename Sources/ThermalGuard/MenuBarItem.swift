import AppKit
import SwiftUI
import ThermalGuardCore

/// Shows the CPU temperature in the menu bar at the top of the screen.
/// Clicking it opens a popover with the whole app.
@MainActor
final class MenuBarItem: NSObject, NSPopoverDelegate {
    static let popoverWidth: CGFloat = 420

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private let monitor: Monitor
    /// Made on the first open and then kept. Its pages do not redraw while the popover is closed.
    private lazy var content = PopoverController(monitor: monitor)

    /// Makes the pages of all tabs while the popover is closed. If it is open, tries again later.
    func makeAllPages() {
        if popover.isShown {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.makeAllPages() }
        } else {
            content.makeAllPages()
        }
    }
    private var clickMonitor: Any?
    private var flashTimer: Timer?
    private var flashOn = false
    private var flashLevel = AlertLevel.warning
    private var isFlashing = false
    private let logBlink = CommandLine.arguments.contains("--log")

    var isPopoverShown: Bool { popover.isShown }
    func close() { popover.performClose(nil) }
    /// The window of the popover while it is open. Used by `--test-banner`.
    var popoverWindow: NSWindow? { popover.isShown ? popover.contentViewController?.view.window : nil }

    init(monitor: Monitor) {
        self.monitor = monitor
        super.init()
        popover.behavior = .transient  // closes when the user clicks somewhere else
        popover.delegate = self
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.wantsLayer = true
        item.button?.layer?.cornerRadius = 4
        NotificationCenter.default.addObserver(forName: .alertSound, object: nil, queue: .main) { [weak self] note in
            let level = note.userInfo?["level"] as? AlertLevel ?? .warning
            let seconds = note.userInfo?["seconds"] as? Double ?? 3
            MainActor.assumeIsolated { self?.flash(level: level, seconds: seconds) }
        }
        update()
    }

    /// Warning shows a yellow background and critical a red one. During a blink the background
    /// turns on and off in the color of the alert.
    func update() {
        let background: AlertLevel? = isFlashing ? (flashOn ? flashLevel : nil)
                                                 : (monitor.level == .normal ? nil : monitor.level)
        let (fill, text): (NSColor?, NSColor) = switch background {
        case .warning: (.systemYellow, .black)
        case .critical: (.systemRed, .white)
        default: (nil, .labelColor)
        }
        if logBlink, (item.button?.layer?.backgroundColor == nil) != (fill == nil) {
            print(String(format: "%.3f background %@", Date().timeIntervalSince1970, fill == nil ? "off" : "on")); fflush(stdout)
        }
        // The item is drawn again only when it changes. Setting the same title on each reading drew it every 2 s.
        if item.button?.layer?.backgroundColor != fill?.cgColor { item.button?.layer?.backgroundColor = fill?.cgColor }
        let weight: NSFont.Weight = monitor.level == .normal ? .regular : .bold
        let title = NSAttributedString(string: formatTemp(monitor.cpu), attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: weight),
            .foregroundColor: text,
        ])
        if item.button?.attributedTitle != title { item.button?.attributedTitle = title }
    }

    @objc func toggle() {
        // Option-click opens the All Sensors window, a hidden window for people who want every sensor.
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            if popover.isShown { popover.performClose(nil) }
            AllSensorsWindow.shared.show()
            return
        }
        if popover.isShown { popover.performClose(nil) } else { show() }
    }

    /// False while macOS hides the item, because the menus of the active app need the room. The window of the item is
    /// then off the screen.
    private var isItemOnScreen: Bool {
        guard let w = item.button?.window, let screen = w.screen else { return false }
        return w.occlusionState.contains(.visible) && screen.frame.contains(NSPoint(x: w.frame.midX, y: w.frame.midY))
    }

    /// This is a small empty window below the right part of the menu bar. While the item is hidden, the popover points
    /// at it.
    /// Without it the popover pointed at the hidden item and was pushed to the left edge of the screen.
    private lazy var anchor: NSWindow = {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: true)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .statusBar
        w.isReleasedWhenClosed = false
        return w
    }()
    private var usesAnchor = false
    private var itemObservers: [Any] = []

    /// Points the popover at the item, or at `anchor` while the item is hidden.
    private func place() {
        if isItemOnScreen, let button = item.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if usesAnchor { anchor.orderOut(nil) }
            usesAnchor = false
        } else if let screen = NSScreen.main, let view = anchor.contentView {
            let f = screen.visibleFrame
            anchor.setFrameOrigin(NSPoint(x: f.maxX - MenuBarItem.popoverWidth / 2 - 12, y: f.maxY - 1))
            anchor.orderFront(nil)
            popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
            usesAnchor = true
        }
    }

    func show() {
        guard item.button != nil, !popover.isShown else { return }
        content.willShow()
        if popover.contentViewController == nil { popover.contentViewController = content }
        place()
        // When macOS shows the item again, for example after a switch to an app with fewer menus, the popover moves to it.
        if itemObservers.isEmpty {
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMoveNotification] {
                itemObservers.append(NotificationCenter.default.addObserver(forName: name, object: item.button?.window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, self.popover.isShown, self.usesAnchor, self.isItemOnScreen else { return }
                        self.place()
                    }
                })
            }
        }
        NSApp.activate()
        // .transient alone did not close the popover on clicks in other apps.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.popover.performClose(nil) }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        content.didClose()
        monitor.popoverClosed()
        if usesAnchor { anchor.orderOut(nil) }
        usesAnchor = false
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
    }

    /// Blinks the background of the menu bar temperature while the alert sound plays.
    func flash(level: AlertLevel, seconds: Double) {
        flashTimer?.invalidate()
        flashLevel = level
        isFlashing = true
        flashOn = true
        update()
        let end = Date().addingTimeInterval(max(seconds, 1))
        flashTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date() >= end {
                    timer.invalidate()
                    self.isFlashing = false
                } else {
                    self.flashOn.toggle()
                }
                self.update()
            }
        }
        RunLoop.main.add(flashTimer!, forMode: .common)
    }

    /// `ThermalGuard --bench-tabs` opens each tab a few times. For each switch it prints the time until
    /// the screen changes and the time until the page is shown. Then it closes and opens the popover
    /// again. With `--stay` it stops on the Sensors tab and keeps the app open.
    func benchTabs() {
        let t0 = CACurrentMediaTime()
        show()
        popover.contentViewController?.view.window?.displayIfNeeded()
        print(String(format: "open %.0f ms", (CACurrentMediaTime() - t0) * 1000))
        var lines: [WindowTab: [String]] = [:]
        let order = Array(repeating: WindowTab.allCases, count: 3).flatMap { $0 }
        func step(_ i: Int) {
            guard i < order.count else {
                for t in WindowTab.allCases { print("\(t.rawValue): " + lines[t, default: []].joined(separator: ", ")) }
                if CommandLine.arguments.contains("--stay") { monitor.tab = .sensors; return }
                monitor.tab = .status
                popover.performClose(nil)
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    let t0 = CACurrentMediaTime()
                    self.show()
                    self.popover.contentViewController?.view.window?.displayIfNeeded()
                    print(String(format: "open again %.0f ms", (CACurrentMediaTime() - t0) * 1000))
                    fflush(stdout); exit(0)
                }
                return
            }
            let tab = order[i]
            let t0 = CACurrentMediaTime()
            monitor.tab = tab
            content.view.layoutSubtreeIfNeeded()
            content.view.window?.displayIfNeeded()
            CATransaction.flush()
            let click = (CACurrentMediaTime() - t0) * 1000
            func wait() {
                if content.isPageShown(tab) {
                    content.view.layoutSubtreeIfNeeded()
                    content.view.window?.displayIfNeeded()
                    let page = (CACurrentMediaTime() - t0) * 1000
                    lines[tab, default: []].append(String(format: "%.0f/%.0f ms", click, page))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { step(i + 1) }
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { wait() }
                }
            }
            wait()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { step(0) }
    }

    /// Prints where the item and the popover are. Used by `--test-hidden-item`.
    func logFrames(_ name: String) {
        let b = item.button?.window?.frame ?? .zero
        let p = popover.contentViewController?.view.window?.frame ?? .zero
        print("\(name): item x \(Int(b.minX))...\(Int(b.maxX)) shown \(isItemOnScreen), popover x \(Int(p.minX))...\(Int(p.maxX)), arrow at item \(popover.positioningRect == item.button?.bounds && !usesAnchor)")
        fflush(stdout)
    }

    @objc func setFanMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = FanMode(rawValue: raw) else { return }
        monitor.fanMode = mode
        monitor.applyFanMode()
    }
}

/// Current readings and fan speed choices. Used by the dock menu.
@MainActor
func readingsMenu(monitor: Monitor, target: AnyObject) -> NSMenu {
    let m = NSMenu()
    m.autoenablesItems = false
    let s = monitor.snapshot
    m.addItem(infoItem("CPU \(formatTemp(monitor.cpu)), macOS heat level \(s.pressure.label)"))
    if monitor.showsSpeed {
        let cores = monitor.speedFromEfficiencyCores ? " (efficiency cores)" : ""
        m.addItem(infoItem("CPU speed \(formatPercent(monitor.cpuSpeedPercent))\(cores)"))
    }
    for f in s.fans { m.addItem(infoItem("\(Fan.name(index: f.index, count: s.fans.count)): \(Int(f.rpm)) rpm")) }
    if monitor.fans.helperInstalled {
        m.addItem(.separator())
        for mode in FanMode.allCases where mode != .fixed {
            let item = NSMenuItem(title: "Fans: \(mode.rawValue)", action: #selector(MenuBarItem.setFanMode(_:)), keyEquivalent: "")
            item.representedObject = mode.rawValue
            item.target = target
            item.state = monitor.fanMode == mode ? .on : .off
            m.addItem(item)
        }
    }
    return m
}

/// A grey menu line that shows a reading. It cannot be clicked.
func infoItem(_ title: String) -> NSMenuItem {
    let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    i.isEnabled = false
    return i
}
