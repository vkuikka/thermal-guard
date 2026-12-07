import AppKit
import SwiftUI
import ThermalGuardCore

/// A window with every sensor that the app can read: the temperature sensors that macOS names, and the SMC keys for
/// temperature, power, voltage, current and fans. You open it by Option-clicking the menu bar icon.
@MainActor
final class AllSensorsWindow: NSObject, NSWindowDelegate {
    static let shared = AllSensorsWindow()

    private var window: NSWindow?
    private let model = AllSensorsModel()

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "All Sensors"
            w.contentView = NSHostingView(rootView: AllSensorsView(model: model))
            w.contentMinSize = NSSize(width: 560, height: 300)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        // macOS does not always let the app take focus from the app in front, and the window then opened behind it.
        // orderFrontRegardless puts it in front anyway.
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
        model.start()
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
    }
}

/// Reads all sensors every 2 s while the window is open.
@MainActor
final class AllSensorsModel: ObservableObject {
    @Published private(set) var items: [SensorListItem] = []
    @Published private(set) var isLoading = true
    private var timer: Timer?
    private var isReading = false

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        guard !isReading else { return }
        isReading = true
        Monitor.readQueue.async {
            let items = AllSensors.read()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.items = items
                    self.isReading = false
                    self.isLoading = false
                }
            }
        }
    }
}

struct AllSensorsView: View {
    @ObservedObject var model: AllSensorsModel
    @State private var search = ""
    @State private var kind: SensorListItem.Kind?
    @State private var sortOrder = [KeyPathComparator(\Row.sourceOrder), KeyPathComparator(\Row.name), KeyPathComparator(\Row.key)]

    /// A table row. Table sorts by key paths, so the optional value gets a sortable copy.
    struct Row: Identifiable {
        let item: SensorListItem
        var id: String { item.id }
        var name: String { item.name }
        var key: String { item.key }
        var source: String { item.source.rawValue }
        var sourceOrder: Int { item.source == .macOS ? 0 : 1 }
        var shownAs: String { item.shownAs }
        var kind: String { item.kind.rawValue }
        var sortValue: Double { item.value ?? -.infinity }
    }

    private var rows: [Row] {
        let words = search.lowercased().split(separator: " ")
        return model.items
            .filter { kind == nil || $0.kind == kind }
            .filter { item in
                let text = "\(item.name) \(item.key) \(item.source.rawValue) \(item.shownAs) \(item.kind.rawValue)".lowercased()
                return words.allSatisfy { text.contains($0) }
            }
            .map(Row.init)
            .sorted(using: sortOrder)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Kind", selection: $kind) {
                    Text("All").tag(SensorListItem.Kind?.none)
                    ForEach(SensorListItem.Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }
            .padding(10)
            Table(rows, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.name)
                TableColumn("Key", value: \.key) { Text($0.key).font(.body.monospaced()) }
                    .width(min: 50, ideal: 60, max: 80)
                TableColumn("Source", value: \.source).width(min: 50, ideal: 60, max: 80)
                TableColumn("Shown in the app as", value: \.shownAs)
                TableColumn("Value", value: \.sortValue) { row in
                    Text(Self.format(row.item)).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 70, ideal: 90, max: 120)
            }
            footer
        }
    }

    private var footer: some View {
        let macOS = model.items.filter { $0.source == .macOS }.count
        let smc = model.items.count - macOS
        // Intel Macs have no sensors with names from macOS, and their sensors do not switch off.
        let text = model.isLoading
            ? "Reading the sensors..."
            : SMCReader.isAppleSilicon
            ? "\(macOS) sensors with names from macOS, \(smc) SMC keys. Apple does not say what the SMC keys measure. Temperatures below 15 °C are usually from parts that are switched off."
            : "\(smc) SMC keys. Apple does not say what they measure."
        return Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
    }

    static func format(_ item: SensorListItem) -> String {
        guard let v = item.value else { return "" }
        switch item.kind {
        case .temperature:
            let unit = TemperatureUnit.current
            return String(format: "%.1f%@", unit.convert(v), unit.rawValue)
        case .power: return String(format: "%.2f W", v)
        case .voltage: return String(format: "%.3f V", v)
        case .current: return String(format: "%.3f A", v)
        case .fan: return String(format: "%.0f rpm", v)
        }
    }
}
