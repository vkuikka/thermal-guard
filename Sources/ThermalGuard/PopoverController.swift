import AppKit
import Combine
import SwiftUI

/// Holds the content of the popover. That is the tab bar, the open page and the last error.
/// A page is made the first time its tab is opened and then kept. Going back to a tab is then instant.
/// While a new page is made, a skeleton of the same height is shown. Hidden pages and a closed
/// popover do not redraw on new readings.
@MainActor
final class PopoverController: NSViewController {
    private let monitor: Monitor
    private let stack = NSStackView()
    /// Holds the pages. Pages of other tabs are hidden, not removed, because adding a page back
    /// to the window draws it again from the start.
    private let container = NSView()
    /// Set to the SwiftUI height of the shown page. A page only has its top pinned. A page that is
    /// taller than the container is then cut at the bottom. It never covers the tab bar.
    private lazy var containerHeight = container.heightAnchor.constraint(equalToConstant: 0)
    private var pages: [WindowTab: NSViewController] = [:]
    private var relays: [WindowTab: PageRelay] = [:]
    private lazy var barRelay = PageRelay(monitor: monitor)
    private var current: NSViewController?
    private var tabObserver: AnyCancellable?
    /// Last height of each page. The skeleton has this height. The popover then keeps its size when
    /// the page replaces the skeleton.
    private var heights: [WindowTab: CGFloat] = [:]

    init(monitor: Monitor) {
        self.monitor = monitor
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// True when the page of the tab is made and shown. Used by `--bench-tabs`.
    func isPageShown(_ tab: WindowTab) -> Bool { pages[tab] != nil && current === pages[tab] }

    /// Called before the popover opens. The open page gets the readings that came while it was closed.
    func willShow() {
        _ = view
        barRelay.show(updateNow: true)
        if let tab = currentTab {
            relays[tab]?.show(updateNow: true)
            monitor.pageOpened(tab)
        }
        updateSize()
    }

    /// Makes the pages of all tabs, one at a time, while the popover is closed. Called a few seconds
    /// after launch, so no tab needs a skeleton later.
    func makeAllPages() {
        _ = view
        let missing = WindowTab.allCases.filter { pages[$0] == nil }
        guard let tab = missing.first else { return }
        let page = page(for: tab)
        relays[tab]?.hide()
        if page.parent == nil { attach(page) }
        page.view.isHidden = true
        page.view.layoutSubtreeIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.makeAllPages() }
    }

    func didClose() {
        barRelay.hide()
        relays.values.forEach { $0.hide() }
    }

    private var currentTab: WindowTab? { pages.first { $0.value === current }?.key }

    override func loadView() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        view = stack
        add(NSHostingController(rootView: TabBar(relay: barRelay)), at: 0)
        stack.addArrangedSubview(container)
        container.widthAnchor.constraint(equalToConstant: MenuBarItem.popoverWidth).isActive = true
        containerHeight.isActive = true
        add(NSHostingController(rootView: ErrorFooter(fans: monitor.fans) { [weak self] in self?.queueSizeUpdate() }), at: 2)
        // The frame of the bar does not change when the alert banner appears in an open popover: the popover
        // keeps the old size, and the banner and the page overlap. So the bar tells its new SwiftUI height.
        barRelay.onHeightChange = { [weak self] in self?.queueSizeUpdate() }
        // The first page is made now. The popover then opens with its content and the right size.
        swap(to: page(for: monitor.tab), tab: monitor.tab)
        tabObserver = monitor.$tab.dropFirst().removeDuplicates().sink { [weak self] tab in self?.open(tab) }
        // `makeAllPages` makes the view while the popover is closed. The pages then must not redraw on each reading.
        // When the popover opens, `willShow` shows them again.
        didClose()
    }

    private func open(_ tab: WindowTab) {
        if let page = pages[tab] {
            swap(to: page, tab: tab)
            return
        }
        swap(to: NSHostingController(rootView: PageSkeleton(height: heights[tab] ?? 400)), tab: nil)
        // The wait lets the skeleton appear on screen before the page is made.
        // `--slow-skeleton` keeps the skeleton for 5 s, for screenshots.
        let wait = CommandLine.arguments.contains("--slow-skeleton") ? 5 : 0.02
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.monitor.tab == tab else { return }
            self.swap(to: self.page(for: tab), tab: tab)
        }
    }

    private func page(for tab: WindowTab) -> NSViewController {
        if let page = pages[tab] { return page }
        let relay = PageRelay(monitor: monitor)
        let page = NSHostingController(rootView: ContentView(relay: relay, tab: tab))
        pages[tab] = page
        relays[tab] = relay
        return page
    }

    /// Shows the view in place of the current page. `tab` is nil for the skeleton.
    private func swap(to vc: NSViewController, tab: WindowTab?) {
        if let current {
            if let tab = currentTab {
                relays[tab]?.hide()
                current.view.isHidden = true
            } else {
                current.view.removeFromSuperview()
                current.removeFromParent()
            }
        }
        if vc.parent == nil { attach(vc) }
        vc.view.isHidden = false
        if let tab { relays[tab]?.show(updateNow: false) }
        current = vc
        if let tab { monitor.pageOpened(tab) }
        updateSize()
    }

    private func attach(_ vc: NSViewController) {
        (vc as? any HostingSizing)?.useContentSize()
        addChild(vc)
        container.addSubview(vc.view)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            vc.view.topAnchor.constraint(equalTo: container.topAnchor),
            vc.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        ])
        watchSize(vc)
    }

    private func add(_ vc: NSViewController, at index: Int) {
        (vc as? any HostingSizing)?.useContentSize()
        addChild(vc)
        stack.insertArrangedSubview(vc.view, at: index)
        watchSize(vc)
    }

    /// Sets the popover size again when the view gets a new size, for example when the Sensors page gets all
    /// sensors or the stress test shows its step. A new reading that changes only numbers does not change the
    /// size, so the popover is not measured on each reading. AppKit calls `preferredContentSizeDidChange(for:)`
    /// only for presented view controllers, not for children like these.
    private func watchSize(_ vc: NSViewController) {
        vc.view.postsFrameChangedNotifications = true
        sizeObservers.append(NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: vc.view, queue: .main
        ) { [weak self, weak vc] _ in
            MainActor.assumeIsolated {
                guard let self, let vc, !vc.view.isHidden, vc.parent === self else { return }
                self.queueSizeUpdate()
            }
        })
    }

    /// The frame changes during a layout pass. A size change in the middle of it put the page at the bottom of the
    /// popover, so the size is set after the pass.
    private func queueSizeUpdate() {
        guard !sizeUpdateQueued else { return }
        sizeUpdateQueued = true
        DispatchQueue.main.async {
            self.sizeUpdateQueued = false
            self.updateSize()
        }
    }

    private var sizeObservers: [NSObjectProtocol] = []
    private var sizeUpdateQueued = false

    /// The popover follows `preferredContentSize`. The height is the SwiftUI height of each part.
    /// The fitting size of the stack view was sometimes too small. The page was then squeezed.
    private func updateSize() {
        guard let page = current else { return }
        let start = DispatchTime.now().uptimeNanoseconds
        let pageHeight = idealHeight(page)
        if let tab = currentTab { heights[tab] = pageHeight }
        if containerHeight.constant != pageHeight { containerHeight.constant = pageHeight }
        let height = children.filter { !$0.view.isHidden && $0.view.superview != nil }.map(idealHeight).reduce(0, +)
        let size = NSSize(width: MenuBarItem.popoverWidth, height: height)
        if logSizes {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            print("size page \(pageHeight) total \(height) popover \(view.window?.contentView?.frame.height ?? 0) in \(String(format: "%.2f", ms)) ms")
            fflush(stdout)
        }
        if preferredContentSize != size { preferredContentSize = size }
    }

    private let logSizes = CommandLine.arguments.contains("--log")

    private func idealHeight(_ vc: NSViewController) -> CGFloat {
        let fit = NSSize(width: MenuBarItem.popoverWidth, height: 10_000)
        return (vc as? any HostingSizing)?.idealSize(in: fit).height ?? vc.view.fittingSize.height
    }
}

/// Lets the controller size any hosting controller, whatever its root view.
private protocol HostingSizing {
    func useContentSize()
    func idealSize(in size: NSSize) -> NSSize
}

extension NSHostingController: HostingSizing {
    fileprivate func useContentSize() { sizingOptions = [.intrinsicContentSize, .preferredContentSize] }
    fileprivate func idealSize(in size: NSSize) -> NSSize { sizeThatFits(in: size) }
}
