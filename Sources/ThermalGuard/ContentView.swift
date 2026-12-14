import SwiftUI
import Charts
import Combine
import ThermalGuardCore

/// The alert banner, the tab picker and the quit button above the pages.
struct TabBar: View {
    @ObservedObject var relay: PageRelay
    private var monitor: Monitor { relay.monitor }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if monitor.level >= .warning { AlertBanner(level: monitor.level) }
            HStack {
                Picker("Tab", selection: monitor.binding(\.tab)) {
                    ForEach(WindowTab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power").font(.system(size: 14, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help("Quit Thermal Guard")
            }
        }
        // The same margin as the pages have, so the banner and the tabs start at the left edge of the boxes below.
        .padding([.horizontal, .top], 12)
        .padding(.bottom, 10)
        .frame(width: MenuBarItem.popoverWidth, alignment: .leading)
        // The alert banner makes the bar taller. The popover must then grow.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in relay.onHeightChange() }
    }
}

struct AlertBanner: View {
    let level: AlertLevel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(level == .critical ? "Mac is too hot" : "Mac is getting hot").font(.headline)
            Text(level == .critical
                 ? "Uncover the fan vents and stop heavy work now."
                 : "Check that the fan vents are not covered.")
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(nsColor: DockIcon.color(for: level)), in: RoundedRectangle(cornerRadius: 6))
    }
}

/// The last fan control error under the page.
struct ErrorFooter: View {
    @ObservedObject var fans: FanController
    /// Called when the error appears, changes its height or goes away.
    var onHeightChange: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            if let e = fans.lastError {
                Text(e).foregroundStyle(.red).font(.callout).textSelection(.enabled)
                    .padding([.horizontal, .bottom], 12)
                    .frame(width: MenuBarItem.popoverWidth, alignment: .leading)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in onHeightChange() }
    }
}

/// Gray blocks in the shape of a page. Shown for a moment while a page is made.
struct PageSkeleton: View {
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(0..<max(1, Int(height / 90)), id: \.self) { _ in
                RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)).frame(height: 76)
            }
        }
        .padding(12)
        .frame(width: MenuBarItem.popoverWidth, height: height, alignment: .top)
    }
}

/// Passes the changes of the monitor on to one view, but only while the view is shown.
/// Hidden pages then do not redraw on each reading.
@MainActor
final class PageRelay: ObservableObject {
    let monitor: Monitor
    private var changeObserver: AnyCancellable?
    private var isShown = true
    private var missedChange = false
    /// Called when the view of the tab bar gets a new height.
    var onHeightChange: () -> Void = {}

    init(monitor: Monitor) {
        self.monitor = monitor
        changeObserver = monitor.objectWillChange.sink { [weak self] _ in
            guard let self else { return }
            if self.isShown { self.send() } else { self.missedChange = true }
        }
    }

    func hide() { isShown = false }

    /// With `updateNow` false, the view first appears as it was, and gets the new readings a moment
    /// later. The screen then changes right after a click.
    func show(updateNow: Bool) {
        isShown = true
        guard missedChange else { return }
        missedChange = false
        if updateNow {
            send()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                guard let self, self.isShown else { return }
                self.send()
            }
        }
    }

    private func send() {
        objectWillChange.send()
    }
}

extension Monitor {
    func binding<T>(_ key: ReferenceWritableKeyPath<Monitor, T>) -> Binding<T> {
        Binding(get: { self[keyPath: key] }, set: { self[keyPath: key] = $0 })
    }
}

/// One tab page of the popover.
struct ContentView: View {
    @ObservedObject var relay: PageRelay
    @ObservedObject var fans: FanController
    let tab: WindowTab
    private var monitor: Monitor { relay.monitor }
    /// The charts are made a moment after the rest of the page. The popover then opens without waiting for them.
    @State private var chartsShown = false

    init(relay: PageRelay, tab: WindowTab) {
        self.relay = relay
        self.fans = relay.monitor.fans
        self.tab = tab
    }

    private func bind<T>(_ key: ReferenceWritableKeyPath<Monitor, T>) -> Binding<T> { monitor.binding(key) }

    var body: some View {
        Group {
            switch tab {
            case .status:
                page {
                    status
                    HStack {
                        Image(systemName: "clock").foregroundStyle(.secondary)
                        Picker("Chart range", selection: bind(\.chartRange)) {
                            ForEach(ChartRange.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    GroupBox { chartOrSkeleton(chart, height: 130) } label: { Label("CPU temperature", systemImage: "thermometer.medium") }
                    if monitor.showsSpeed {
                        GroupBox { chartOrSkeleton(speedChart, height: 90) } label: { Label("CPU speed", systemImage: "gauge.with.dots.needle.67percent") }
                    }
                }
                .task {
                    try? await Task.sleep(for: .milliseconds(30))
                    chartsShown = true
                }
            case .sensors:
                page { sensorGrid }
            case .power:
                page { powerPage }
            case .apps:
                page {
                    HStack {
                        Text("Apps by CPU use").font(.headline)
                        InfoButton(text: "Activity Monitor shows 100% for each busy core. Here the numbers are divided by the number of cores, so all apps together add up to at most 100%.")
                    }
                    // The answers are above the list. The list changes order and length with each `ps` reading, and
                    // answers below it moved up and down while the user read them.
                    if !monitor.explanations.isEmpty { explanationList }
                    appList
                }
            case .settings:
                settingsPage
            }
        }
        .frame(width: MenuBarItem.popoverWidth)
    }

    @ViewBuilder private func chartOrSkeleton(_ chart: some View, height: CGFloat) -> some View {
        if chartsShown {
            chart.frame(height: height).padding(4)
        } else {
            RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.08)).frame(height: height).padding(4)
        }
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
    }

    private var unit: TemperatureUnit { monitor.temperatureUnit }

    private var levelColor: Color { Color(nsColor: DockIcon.color(for: monitor.level)) }

    private var status: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 0) {
                metric(symbol: "thermometer.medium", value: formatTemp(monitor.cpu),
                       color: monitor.level == .normal ? .primary : levelColor)
                    .frame(width: 190, alignment: .leading)
                if monitor.showsSpeed {
                    metric(symbol: "gauge.with.dots.needle.67percent", value: formatPercent(monitor.cpuSpeedPercent),
                           color: monitor.speedFromEfficiencyCores ? Self.efficiencyColor : .primary)
                    InfoButton(text: speedCaption).padding(.leading, 6)
                }
            }
            if monitor.simulatedCPU != nil { Text("Simulated").font(.caption).foregroundStyle(.orange) }
            if let limit = monitor.snapshot.macOSSpeedLimit, limit < 100 {
                Text("macOS limits the CPU to \(limit)%.").font(.caption).foregroundStyle(.orange)
            }
            HStack(spacing: 0) {
                FanRow(fans: monitor.snapshot.fans)
                InfoButton(text: fanInfo).padding(.leading, 6)
            }
        }
    }

    private func metric(symbol: String, value: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(.secondary).frame(width: 30)
            Text(value)
                .font(.system(size: 36, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
        }
    }

    private var fanInfo: String {
        let fans = monitor.snapshot.fans
        let lines = fans.map { f in
            "\(Fan.name(index: f.index, count: fans.count)): \(Int(f.rpm)) rpm, max \(Int(f.maxRPM)) rpm."
        }
        return (["Fan speed as a percent of the max speed. The left fan is first."] + lines)
            .joined(separator: "\n")
    }

    private var speedCaption: String {
        if !CPUSpeed.learnsTopSpeed {
            var text = "Highest speed of the \(SMCReader.fastestCoreName.lowercased()) cores in the last 30 s, as macOS counts it."
            if let max = CPUSpeed.maxGHz { text += " 100% is the top speed of the chip, \(String(format: "%.2f", max)) GHz." }
            text += " With only light work the cores can stay slower, so a low number does not always mean heat."
            if let e = CPUSpeed.efficiencyMaxGHz {
                text += " When the efficiency cores did more of the work in the last 30 s, the number is light blue and shows the efficiency cores. Then 100% is their top speed, \(String(format: "%.2f", e)) GHz."
            } else {
                text += " If the \(SMCReader.fastestCoreName.lowercased()) cores did not run in the last 30 s, there is no speed to show."
            }
            if ProcessInfo.processInfo.isLowPowerModeEnabled { text += " Low Power Mode is on. It lowers the top speed." }
            return text
        }
        var text = "Highest speed in the last 30 s."
        if let ref = monitor.speedReference.ghz {
            text += " 100% is the top speed when the CPU is cool, \(String(format: "%.1f", ref)) GHz."
        } else if let max = CPUSpeed.maxGHz {
            text += " 100% is \(String(format: "%.1f", max)) GHz until the app has measured the CPU while it is cool."
        }
        return text
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: 6) {
            if monitor.topApps.isEmpty {
                ForEach(0..<8, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.08)).frame(height: 18)
                }
            }
            ForEach(monitor.topApps) { app in
                HStack(spacing: 8) {
                    Image(nsImage: app.appPath.map { NSWorkspace.shared.icon(forFile: $0) }
                          ?? NSWorkspace.shared.icon(for: .unixExecutable))
                        .resizable().frame(width: 18, height: 18)
                    Text(app.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.secondary.opacity(0.15))
                            Rectangle().fill(app.percent >= 25 ? Color.orange : Color.accentColor)
                                .frame(width: g.size.width * min(1, app.percent / 100))
                        }
                    }
                    .frame(width: 90, height: 6)
                    Text(formatPercent(app.percent)).monospacedDigit().frame(width: 40, alignment: .trailing)
                    if monitor.claudePath != nil || Monitor.isThisApp(app) {
                        Button { monitor.explain(app) } label: { Image(systemName: "questionmark.circle") }
                            .buttonStyle(.borderless)
                            .help("Ask Claude what \(app.name) is")
                            .accessibilityLabel("Ask Claude what \(app.name) is")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Answers of Claude to "what is this app". They stay after the app leaves the list, until the popover closes.
    private var explanationList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(monitor.explanations) { e in
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(e.name).font(.headline)
                            Spacer(minLength: 8)
                            Button { monitor.removeExplanation(e.id) } label: { Image(systemName: "xmark") }
                                .buttonStyle(.borderless)
                                .help("Remove")
                        }
                        if let a = e.answer {
                            answerRow("Purpose", a.purpose)
                            answerRow("Owner", a.owner)
                            answerRow("Disabling", a.disabling)
                            if !a.fixes.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Fixes for high CPU use").font(.caption).foregroundStyle(.secondary)
                                    ForEach(Array(a.fixes.enumerated()), id: \.offset) { i, step in
                                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                                            Text("\(i + 1).").monospacedDigit().foregroundStyle(.secondary)
                                            Text(step).fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        } else if let error = e.error {
                            Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        } else {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Asking Claude").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
            }
        }
        .padding(.bottom, 6)
    }

    /// One part of an answer of Claude: a small label above the text. An empty part is not shown.
    @ViewBuilder private func answerRow(_ label: String, _ text: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Stripes and a moon over the times without readings, mostly while the Mac slept. They are behind the line.
    private func sleepAreas(_ proxy: ChartProxy) -> some View {
        let start = chartStart
        let gaps = ChartLine.gaps(monitor.history.filter { $0.date >= start }.map(\.date))
        return GeometryReader { g in
            if let plotFrame = proxy.plotFrame {
                let plot = g[plotFrame]
                ForEach(gaps, id: \.lowerBound) { gap in
                    if let a = proxy.position(forX: gap.lowerBound), let b = proxy.position(forX: gap.upperBound) {
                        let width = max(0, b - a)
                        ZStack(alignment: .top) {
                            Stripes().stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                                .clipped()
                            if width >= 16 {
                                Image(systemName: "moon.zzz.fill").font(.system(size: 10))
                                    .foregroundStyle(.secondary).padding(.top, 3)
                            }
                        }
                        .frame(width: width, height: plot.height)
                        .offset(x: plot.minX + a, y: plot.minY)
                        .help("The Mac slept")
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// The charts always show the whole range, also before the app has readings for all of it.
    private var chartStart: Date { Date().addingTimeInterval(-monitor.chartRange.seconds) }

    /// Readings inside the chart range as parts of a line, reduced to at most 300 points so long ranges draw fast.
    /// Temperature keeps the highest value per point and speed the lowest, so peaks and drops show.
    private func chartParts(_ value: (Sample) -> Double?, kind: (Sample) -> Bool = { _ in false },
                            gapValue: Double? = nil, keep: Downsample.Keep) -> [ChartLine.Part] {
        let start = chartStart
        let readings = monitor.history.filter { $0.date >= start }.map { ChartLine.Reading(date: $0.date, value: value($0), kind: kind($0)) }
        return ChartLine.parts(readings, gapValue: gapValue, keep: keep)
    }

    /// A time label close to the right edge has no room and shows as "1...". Such a time gets only its line.
    private var timeAxis: some AxisContent {
        let range = monitor.chartRange.seconds
        return AxisMarks { value in
            AxisGridLine()
            AxisTick()
            if let date = value.as(Date.self), -date.timeIntervalSinceNow > range * 0.12 {
                AxisValueLabel()
            }
        }
    }

    /// The color of the CPU speed while only the efficiency cores run.
    static let efficiencyColor = Color.cyan

    private var speedChart: some View {
        Chart {
            ForEach(chartParts({ $0.speedPercent }, kind: { $0.efficiencyOnly }, gapValue: 0, keep: .min), id: \.id) { part in
                ForEach(part.points, id: \.date) { p in
                    LineMark(x: .value("Time", p.date), y: .value("%", p.value), series: .value("Part", part.id))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(part.kind ? Self.efficiencyColor : .green)
                }
            }
        }
        .chartYScale(domain: 0...100)
        .chartXScale(domain: chartStart...Date())
        .chartXAxis { timeAxis }
        .chartBackground { sleepAreas($0) }
    }

    private var chart: some View {
        let s = monitor.settings
        return Chart {
            ForEach(chartParts({ $0.cpu }, keep: .max), id: \.id) { part in
                ForEach(part.points, id: \.date) { p in
                    LineMark(x: .value("Time", p.date), y: .value(unit.rawValue, unit.convert(p.value)),
                             series: .value("Part", part.id))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.accentColor)
                }
            }
            RuleMark(y: .value("Warning", unit.convert(s.warningCelsius)))
                .foregroundStyle(.yellow.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            RuleMark(y: .value("Critical", unit.convert(s.criticalCelsius)))
                .foregroundStyle(.red.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .chartYScale(domain: unit.convert(30)...unit.convert(105))
        .chartXScale(domain: chartStart...Date())
        .chartXAxis { timeAxis }
        .chartBackground { sleepAreas($0) }
    }

    /// Shows the sensors in groups. The CPU group shows the die and each core on Intel. On Apple silicon it shows the
    /// hottest core, and the hottest performance core and efficiency core. The other sensors show a bar.
    @ViewBuilder private var sensorGrid: some View {
        let byKey = Dictionary(monitor.snapshot.sensors.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let appleSilicon = SMCReader.isAppleSilicon
        // On Apple silicon, a group of cores without a reading is off: macOS turns off idle cores.
        let cores: [(name: String, celsius: Double?)] = appleSilicon
            ? [("\(SMCReader.fastestCoreName) cores", "Pcores"), ("Efficiency cores", "Ecores")].filter { SMCReader.hasGroup($0.1) }
                .map { name, key in (name, byKey[key]?.celsius) }
            : (1...8).compactMap { i in byKey["TC\(i)C"].map { ("Core \(i)", $0.celsius) } }
        VStack(alignment: .leading, spacing: 14) {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    if let cpu = byKey[appleSilicon ? SMCReader.cpuKey : "TCXC"] {
                        HStack(alignment: .firstTextBaseline) {
                            Text(formatTemp(cpu.celsius)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(heatColor(cpu.celsius))
                            Text(appleSilicon ? "hottest core" : "die").foregroundStyle(.secondary)
                        }
                    }
                    if !cores.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(cores, id: \.name) { core in
                                VStack(spacing: 2) {
                                    Text(core.celsius.map(formatTemp) ?? "Off").font(.body.monospacedDigit())
                                        .foregroundStyle(core.celsius.map(heatColor) ?? .secondary)
                                    Text(core.name).font(.caption).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                    sensorRows(["TC0P", "TCSA"], byKey)
                }
                .padding(4)
            } label: { Label("CPU", systemImage: "cpu") }
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    sensorRows(["TCGC", "GPU", "TM0P", "Memory"], byKey)
                    if appleSilicon {
                        if byKey["Neural"] != nil {
                            sensorRows(["Neural"], byKey)
                        } else {
                            neuralEngineRow
                        }
                    }
                    sensorRows(["TPCD", "TH0a", "TW0P", "TCHP"], byKey)
                }
                .padding(4)
            } label: { Label("Chips", systemImage: "memorychip") }
            GroupBox { sensorRows(["TB0T", "Ts0P", "TA0V", "TaLP", "TaRF"], byKey).padding(4) }
                label: { Label("Case", systemImage: "laptopcomputer") }
            let more = ["Heatsink", "TPDX", "TaLT", "TaRT", "TAOL"]
            if more.contains(where: { byKey[$0] != nil }) {
                GroupBox { sensorRows(more, byKey).padding(4) } label: {
                    HStack(spacing: 6) {
                        Label("More sensors", systemImage: "thermometer.medium")
                        InfoButton(text: "Apple does not say what each sensor measures. These names are from tables that other people made, and they were not checked on a Mac like this one.")
                    }
                }
            }
        }
    }

    /// The Neural Engine row without a temperature. macOS turns the Neural Engine off while no app uses it, and its
    /// sensors then give no temperature: the row says "Off". On a chip where the app knows no Neural Engine keys, the
    /// row has a button that finds them.
    private var neuralEngineRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "brain").foregroundStyle(.secondary).frame(width: 20)
            Text("Neural Engine")
            Spacer(minLength: 8)
            if SMCReader.hasGroup("Neural") {
                Text("Off").foregroundStyle(.secondary)
            } else if let ends = monitor.sensorSearchEnds {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("Finding, \(max(0, Int(ends.timeIntervalSince(context.date).rounded(.up)))) s")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } else {
                if monitor.sensorSearchFailed {
                    Text("Not found").foregroundStyle(.secondary)
                }
                Button("Find sensor") { monitor.findNeuralEngineSensors() }
                    .controlSize(.small)
                    .disabled(monitor.stressStep != nil || Demo.isOn)
                    .help("Runs the Neural Engine for \(Int(monitor.sensorSearch.seconds)) s to find its temperature sensor")
            }
        }
    }

    /// The power of each part, the stress test and the battery time.
    @ViewBuilder private var powerPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !monitor.power.isEmpty {
                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        stressStatus
                        powerRows
                    }
                    .padding(4)
                } label: {
                    HStack(spacing: 6) {
                        Label("Power", systemImage: "bolt")
                        InfoButton(text: powerInfo)
                        Spacer()
                        if monitor.stressStep != nil {
                            Button("Stop") { monitor.stopStressTest() }.controlSize(.small)
                        } else {
                            Button("Stress test") { monitor.startStressTest() }
                                .controlSize(.small)
                                .disabled(monitor.sensorSearchEnds != nil)
                                .help("Runs the chip at full load for \(Int(monitor.stressTest.seconds)) s to find the highest power")
                            Button("Reset") { monitor.resetPowerPeaks() }
                                .controlSize(.small)
                                .help("Forget the highest power values")
                        }
                    }
                }
            }
            if let battery = monitor.battery {
                GroupBox { batteryRows(battery).padding(4) } label: {
                    HStack(spacing: 6) {
                        Label("Battery", systemImage: "battery.75percent")
                        InfoButton(text: batteryInfo(battery) + (monitor.shownChargeLimit == nil ? "" : "\n\n" + chargeLimitInfo),
                                   button: monitor.smcChargeLimit == nil || (fans.helperInstalled && !fans.helperOutdated) ? nil
                                       : (fans.helperInstalled ? "Update helper" : "Allow charge limit", { fans.install() }))
                    }
                }
                if monitor.charger != nil, !chargerInPorts {
                    GroupBox { chargerRows.padding(4) } label: {
                        HStack(spacing: 6) {
                            Label("Charger", systemImage: "powerplug")
                            InfoButton(text: chargerInfo)
                        }
                    }
                }
            }
            if hasPortsBox, !portsAllEmpty {
                GroupBox { portRows.padding(4) } label: {
                    HStack(spacing: 6) {
                        Label("USB-C ports", systemImage: "cable.connector")
                        InfoButton(text: portInfo)
                    }
                }
            }
            if !unmatchedDevices.isEmpty {
                GroupBox { usbDeviceRows.padding(4) } label: {
                    HStack(spacing: 6) {
                        Label("USB devices", systemImage: "externaldrive.connected.to.line.below")
                        InfoButton(text: "The USB devices that are connected to the Mac, also through hubs and dongles. Hubs and the Mac's built-in devices are not listed. \"Part of the hub\" is a device that is built into the hub or dongle, such as its network adapter.\nThe power is what macOS set aside for the device at 5 V, as System Information shows it. The device can take less. A device without a value gets its power in another way, for example from the hub's own power.")
                    }
                }
            }
            if monitor.power.isEmpty && monitor.battery == nil {
                Text("This Mac gives no power readings.").foregroundStyle(.secondary)
            }
        }
    }

    private static let powerSymbols: [String: String] = [
        "CPU": "cpu", "GPU": "display", "Memory": "memorychip", "Neural Engine": "brain",
        PowerMeter.rest: "laptopcomputer", PowerMeter.total: "bolt",
    ]

    /// While the stress test runs, its step and the seconds left. After a test that stopped early, the reason.
    @ViewBuilder private var stressStatus: some View {
        if let step = monitor.stressStep, let ends = monitor.stressStepEnds {
            let number = (StressTest.steps.firstIndex(of: step) ?? 0) + 1
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let left = max(0, Int(ends.timeIntervalSince(context.date).rounded(.up)))
                Text("Stress test, step \(number) of \(StressTest.steps.count): \(step.rawValue), \(left) s left")
                    .font(.callout).foregroundStyle(.orange)
            }
        } else if let reason = monitor.stressStopReason {
            Text(reason).font(.callout).foregroundStyle(.orange)
        } else if !monitor.stressTestDone, !Demo.isOn {
            Text("Run the stress test to find the highest power of each part.").font(.callout).foregroundStyle(.secondary)
        }
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            Text("Low Power Mode is on. It lowers the highest power.").font(.callout).foregroundStyle(.secondary)
        }
    }

    /// One row for each part: the power in watts and a bar that is full at the highest power the app has seen.
    /// A line is above the total.
    private var powerRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(monitor.power) { r in
                if r.part == PowerMeter.total { Divider() }
                HStack(spacing: 8) {
                    Image(systemName: Self.powerSymbols[r.part] ?? "bolt").foregroundStyle(.secondary).frame(width: 20)
                    Text(r.part).lineLimit(1).fontWeight(r.part == PowerMeter.total ? .semibold : .regular)
                    Spacer(minLength: 8)
                    LevelBar(fraction: monitor.powerPeaks.percent(r) / 100, color: .accentColor).frame(width: 80)
                    Text(formatWatts(r.watts)).monospacedDigit().frame(width: 56, alignment: .trailing)
                        .fontWeight(r.part == PowerMeter.total ? .semibold : .regular)
                }
                .help("Highest: \(formatWatts(monitor.powerPeaks.watts[r.part] ?? r.watts))")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var powerInfo: String {
        var text = "Power on average over the last 2 s while this window is open, and over 10 s while it is closed."
        text += " A bar is full at the highest power that the app has seen for that part on this Mac. Reset forgets these values."
        text += " The stress test runs the \(StressTest.steps.map(\.rawValue).filter { $0 != StressTest.Step.all.rawValue }.joined(separator: ", ")) at full load, one after another and then together, for \(Int(monitor.stressTest.seconds)) s. It stops early when the CPU reaches the warning temperature or macOS raises the heat level."
        let peaks = monitor.power.compactMap { r in monitor.powerPeaks.watts[r.part].map { "\(r.part) \(formatWatts($0))" } }
        if !peaks.isEmpty { text += "\nHighest: " + peaks.joined(separator: ", ") + "." }
        if SMCReader.isAppleSilicon {
            text += "\nThe chip counts the energy of the CPU, GPU, memory and Neural Engine. The SMC gives the total power of the Mac. It does not count the power that charges the battery. \(PowerMeter.rest) is the total minus the parts above it."
        } else {
            if PowerMeter.cpuIncludesGraphics {
                text += "\nThe SMC gives the power of the CPU and the total power of the Mac. The total does not count the power that charges the battery. The CPU power includes the graphics, which are on the same chip."
            } else {
                text += "\nThe chip counts its own energy and that of the graphics. The CPU is the chip without the graphics. The SMC gives the total power of the Mac. It does not count the power that charges the battery."
            }
        }
        return text
    }

    private func batteryRows(_ b: BatteryReading) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            let state = b.onBattery ? (text: "", info: nil) : chargeState(b)
            let ready = !monitor.chargeLimitNeedsHelper || (fans.helperInstalled && !fans.helperOutdated)
            BatteryBar(percent: b.percent, wattHours: b.wattHours, state: state.text, stateInfo: state.info,
                       limit: monitor.shownChargeLimit, limitChoices: monitor.chargeLimitChoices, canSetLimit: ready,
                       setLimit: { monitor.setChargeLimit($0) })
            if let e = monitor.chargeLimitError {
                Text(e).font(.callout).foregroundStyle(.red).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if let w = monitor.averageUseWatts, let h = b.hours(at: w) {
                batteryRow("gauge.with.dots.needle.33percent", "At the current use, \(formatWatts(w))", formatHours(h))
            }
            if let peak = monitor.powerPeaks.watts[PowerMeter.total], let h = b.hours(at: peak) {
                batteryRow("flame", "At the highest power, \(formatWatts(peak))", formatHours(h))
            }
            if let m = b.macOSMinutesLeft {
                batteryRow("clock", "macOS estimate", formatHours(Double(m) / 60))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func batteryRow(_ symbol: String, _ label: String, _ value: String, info: String? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20)
            Text(label).lineLimit(1)
            if let info { InfoButton(text: info) }
            Spacer(minLength: 8)
            Text(value).monospacedDigit()
        }
    }

    /// The USB-C ports box. The app reads the port chips only on Intel Macs. Apple silicon has other chips.
    private var hasPortsBox: Bool { !SMCReader.isAppleSilicon && !Demo.isOn }

    /// True when the app read the ports and nothing is connected. The USB-C ports box is then not shown.
    private var portsAllEmpty: Bool {
        guard fans.helperInstalled, !fans.helperOutdated, monitor.portError == nil, let ports = monitor.usbPorts else { return false }
        return !ports.contains(where: \.connected)
    }

    /// True when the USB-C ports box shows the charger in use, with its name and power. The Charger box is then
    /// not shown.
    private var chargerInPorts: Bool {
        hasPortsBox && fans.helperInstalled && !fans.helperOutdated && (monitor.usbPorts ?? []).contains(where: isChargingPort)
    }

    /// The charger's name, the power that it offers and the power that comes in. Shown when the USB-C ports box
    /// cannot show the charger, for example on Apple silicon.
    private var chargerRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let c = monitor.charger {
                if let name = c.name { batteryRow("powerplug", name, "") }
                batteryRow(c.name == nil ? "powerplug" : "gauge.with.dots.needle.100percent",
                           chargerMaximum(c), "\(c.ratedWatts) W")
                if let w = c.inWatts {
                    batteryRow("arrow.down.to.line", "Power in", formatWatts(w))
                }
                chargerDropWarning
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chargerMaximum(_ c: ChargerReading) -> String {
        let details = [c.volts.map { String(format: "%.0f V", $0) }, c.amps.map { String(format: "%.2f A", $0) }]
            .compactMap { $0 }.joined(separator: " ")
        return details.isEmpty ? "Maximum" : "Maximum, \(details)"
    }

    /// A warning when the charger stopped giving power 3 or more times in the last hour, for example because of a
    /// bad cable or a power bank that turns itself off.
    @ViewBuilder private var chargerDropWarning: some View {
        let drops = monitor.chargerDisconnects
        if drops.count >= 3, let last = drops.last {
            Text("Stopped giving power \(drops.count) times in the last hour, last at \(last.formatted(date: .omitted, time: .shortened)).")
                .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Where the battery's power goes while the charger is connected, and why it does not charge, with an
    /// explanation for the info button.
    private func chargeState(_ b: BatteryReading) -> (text: String, info: String?) {
        let total = monitor.power.first(where: { $0.part == PowerMeter.total })?.watts
        switch total.flatMap({ monitor.charger?.batteryFlow(total: $0, charging: b.charging) }) {
        case .charging(let w): return ("Charging, \(formatWatts(w))", nil)
        case .giving(let w):
            return ("Battery gives \(formatWatts(w))", "The Mac uses more than the charger gives, so the battery gives the rest.")
        case .idle, nil:
            // Checked before "charging": the battery's chip still says that it charges when the limit has stopped it.
            // The SMC compares its limit with the chip's percent.
            if let smc = monitor.smcChargeLimit, smc < 100, b.chipPercent >= smc - 1, let limit = monitor.shownChargeLimit {
                return ("Held at \(limit)%", "The charge limit holds the battery at \(limit)%.")
            }
            if let m = monitor.macOSChargeLimit, m.limit < 100, b.percent >= m.limit - 1 {
                return ("Held at \(m.limit)%", "The charge limit holds the battery at \(m.limit)%.")
            }
            if b.charging { return ("Charging", nil) }
            if b.percent >= 100 { return ("Full", nil) }
            if let hold = monitor.chargeHold, b.percent >= hold.limitPercent - 1 {
                return ("Held at \(hold.limitPercent)%",
                        hold.reasonText + " in macOS holds the battery at \(hold.limitPercent)%. It is a setting in System Settings, Battery.")
            }
            return ("Not charging", nil)
        }
    }

    private var chargeLimitInfo: String {
        if let m = monitor.macOSChargeLimit {
            let choices = m.choices.dropLast().map { "\($0)%" }.joined(separator: ", ")
            return "Charge limit: drag on the bar to set where the battery stops charging: \(choices) or 100% (no limit). The line on the bar and its percent show the limit. The Mac then uses the charger only."
                + " It is the charge limit of macOS, the same as in System Settings, Battery. macOS keeps it when the app quits."
        }
        var text = "Charge limit: drag on the bar to set where the battery stops charging, from 50% to 100% (no limit). The line on the bar and its percent show the limit. The Mac then uses the charger only."
        text += " Optimized battery charging in macOS can still stop charging at a lower level. To use only this limit, turn it off in System Settings, Battery."
        text += " The limit is in the SMC, so it stays when the app quits. The app sets it again when the SMC loses it, for example after a restart."
        if !(fans.helperInstalled && !fans.helperOutdated) { text += " Setting it needs the same helper as fan control. macOS asks for your password once." }
        return text
    }

    /// The connected USB-C ports, which way the power goes, and a button to change it.
    @ViewBuilder private var portRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !fans.helperInstalled || fans.helperOutdated {
                HStack {
                    Button(fans.helperInstalled ? "Update helper" : "Allow port access") { fans.install() }
                    Spacer()
                }
                Text(fans.helperInstalled
                     ? "The helper is from an older version of the app. It cannot read the ports."
                     : "Reading the ports needs the same helper as fan control. macOS asks for your password once.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let ports = monitor.usbPorts {
                ForEach(ports.filter(\.connected), id: \.number) { p in portRow(p) }
            } else if monitor.portError == nil {
                batteryRow("cable.connector", "Reading the ports", "")
            }
            if let e = monitor.portError {
                Text(e).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One port: what is connected, which way the power goes and how much. The details of the device are in the info
    /// button.
    private func portRow(_ p: UsbPort) -> some View {
        let list = devices(on: p)
        let isHub = list.count > 1 || list.contains(where: \.behindHub)
        let charging = isChargingPort(p)
        let moving = p.powerConnected && (p.macGivesPower || (charging && (monitor.charger?.inWatts ?? 0) >= 0.5))
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                PowerFlow(intoMac: p.powerConnected && !p.macGivesPower, moving: moving)
                Text(portTitle(p, devices: list, isHub: isHub)).lineLimit(1)
                Spacer(minLength: 8)
                if let watts = portWatts(p) { Text(watts).monospacedDigit() }
            }
            Group {
                HStack(spacing: 6) {
                    Text("Port \(usbCNumber(p))" + (isUnusedCharger(p) ? ", not in use" : !p.powerConnected ? ", no power" : ""))
                        .font(.callout).foregroundStyle(.secondary)
                    if let details = portDetails(p) { InfoButton(text: details) }
                    if monitor.swappingPort == p.number {
                        ProgressView().controlSize(.small)
                    } else if p.hasContract, p.canSwap == true {
                        Button(p.macGivesPower ? "Charge this Mac" : "Charge the device") {
                            monitor.setPower(port: p.number, macGivesPower: !p.macGivesPower)
                        }
                        .controlSize(.small)
                        .disabled(monitor.swappingPort != nil)
                    }
                }
                if charging { chargerDropWarning }
                if let e = monitor.swapErrors[p.number] {
                    Text(e).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if isHub { ForEach(list) { d in deviceRow(d) } }
            }
            .padding(.leading, PowerFlow.width + 8)
        }
    }

    /// The name of what is on a port: the charger's own name, the USB device's name, or "Hub".
    private func portTitle(_ p: UsbPort, devices list: [UsbDevice], isHub: Bool) -> String {
        if isChargingPort(p) { return monitor.charger?.name ?? "Charger" }
        if p.powerConnected && !p.macGivesPower { return "Charger" }
        if isHub { return "Hub" }
        return list.first?.name ?? "Device"
    }

    /// The USB devices that are not listed under a port in the USB-C ports box: on a Mac without the box, or when
    /// macOS does not tell the port.
    private var unmatchedDevices: [UsbDevice] {
        let shown = Set((monitor.usbPorts ?? []).filter(\.connected).map { usbCNumber($0) })
        let hasBox = !SMCReader.isAppleSilicon && !Demo.isOn && fans.helperInstalled && !fans.helperOutdated
        return monitor.usbDevices.filter { d in !hasBox || d.usbCPort.map { !shown.contains($0) } ?? true }
    }

    private var usbDeviceRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(unmatchedDevices) { d in deviceRow(d) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One USB device: its name and the power that macOS set aside for it. `showPower` is false for a device directly
    /// on a port, whose power the port row already shows.
    private func deviceRow(_ d: UsbDevice, showPower: Bool = true) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "cable.connector").foregroundStyle(.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name).lineLimit(1)
                if d.partOfHub { Text("Part of the hub").font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            if showPower, let w = d.allocatedWatts { Text("up to " + formatWatts(w)).monospacedDigit() }
        }
    }

    /// The number of a port as macOS numbers it, or the chip number when macOS does not tell it.
    private func usbCNumber(_ p: UsbPort) -> Int { monitor.usbCNumbers[p.number] ?? p.number }

    /// The USB devices on a port, also those behind a hub.
    private func devices(on p: UsbPort) -> [UsbDevice] {
        let n = usbCNumber(p)
        return monitor.usbDevices.filter { $0.usbCPort == n }
    }

    /// The power on a port. For the charger, the power that comes in. For a device that the Mac powers, the most
    /// that their agreement allows: the Mac cannot measure what the device takes.
    private func portWatts(_ p: UsbPort) -> String? {
        if isChargingPort(p), let w = monitor.charger?.inWatts { return formatWatts(w) }
        if let w = p.maxWatts { return "up to " + formatWatts(w) }
        // Without a contract or a USB-C current, the power that macOS set aside for the devices on the port.
        let set = devices(on: p).compactMap(\.allocatedWatts)
        return set.isEmpty ? nil : "up to " + formatWatts(set.reduce(0, +))
    }

    private func isChargingPort(_ p: UsbPort) -> Bool {
        UsbPorts.chargingPort(monitor.usbPorts ?? [], chargerWatts: monitor.charger?.ratedWatts) == p.number
    }

    /// A port that gives power to the Mac while another charger is in use.
    private func isUnusedCharger(_ p: UsbPort) -> Bool {
        p.powerConnected && !p.macGivesPower && monitor.charger != nil && !isChargingPort(p)
    }

    /// The power options of the device on a port, for its info button.
    private func portDetails(_ p: UsbPort) -> String? {
        var lines: [String] = []
        if p.powerConnected { lines.append(p.macGivesPower ? "The Mac gives power." : "The Mac takes power.") }
        if isChargingPort(p), let c = monitor.charger {
            lines.append(chargerMaximum(c) + ", \(c.ratedWatts) W. The power on the right is what comes in now.")
        }
        if isUnusedCharger(p) { lines.append("Not in use: the Mac takes power from one charger at a time, the one with the most power.") }
        if !p.offers.isEmpty { lines.append("The device offers: " + p.offers.map(\.text).joined(separator: ", ") + ".") }
        if !p.takes.isEmpty { lines.append("The device takes: " + p.takes.map(\.text).joined(separator: ", ") + ".") }
        if p.canSwap == false { lines.append("The direction cannot change: the device says that it cannot change it.") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private var portInfo: String {
        var text = "Which way the power goes on each USB-C port with a device, from the chip of the port. The arrows point toward the Mac when it takes power and away from it when it gives power. They move while power moves."
        text += " The Mac and the device agree on the direction when the cable connects. The button asks the device to change it. The device can refuse. Unplugging the cable starts a new agreement."
        text += " The button is only shown for a device that said that it can change the direction. A device that takes power from the Mac says it in the options that it takes. Until it sent them, it has no button."
        text += " The port numbers are the ones that macOS uses, as in System Information."
        text += " Under a port are the USB devices on it, also behind a hub. For a device, the power is what macOS set aside for it at 5 V. The device can take less. For a hub, the Mac cannot tell what each device really takes: the port row shows the most that the hub may take."
        text += " While the Mac gives power, its battery drains faster."
        text += " When the charger stops giving power 3 or more times in an hour, also for a few seconds, a warning shows under it."
        return text
    }

    private var chargerInfo: String {
        var text = "Maximum is the most power that the charger gives at the voltage that it uses now, from macOS. A charger can have more voltages, see USB-C ports. Power in is what the Mac takes from it, on average over the same time as the power above."
        text += " When the Mac uses more than the power in, the battery gives the rest, also while the charger is connected."
        text += " When the charger stops giving power 3 or more times in an hour, also for a few seconds, a warning shows under it. A drop can come from the cable, or from a power bank that turns off or changes its power."
        return text
    }

    private func batteryInfo(_ b: BatteryReading) -> String {
        var text = "How long the battery lasts: the energy left divided by the total power of the Mac."
        text += " The current use is the average of the last 2 minutes."
        if !b.onBattery { text += " On the power adapter the times are for when you unplug the Mac now." }
        text += " The highest power is the highest total that the app has seen. The stress test finds it."
        text += " The battery gives 3 to 5% more than the total, so it runs out a little sooner."
        if b.onBattery { text += " macOS makes its own estimate from a longer time." }
        return text
    }

    /// Display name and symbol for each sensor key.
    private static let sensorLooks: [String: (name: String, symbol: String)] = [
        "TC0P": ("Near the CPU", "cpu"),
        "TCSA": ("CPU system agent", "point.3.connected.trianglepath.dotted"),
        "TCGC": ("Graphics", "display"),
        "GPU": ("Graphics", "display"),
        "TM0P": ("Memory", "memorychip"),
        "TPCD": ("Platform controller hub", "square.grid.3x3.square"),
        "TH0a": ("SSD", "internaldrive"),
        "TW0P": ("Wi-Fi", "wifi"),
        "TB0T": ("Battery", "battery.75percent"),
        "Ts0P": ("Palm rest", "hand.raised"),
        "TA0V": ("Ambient air", "wind"),
        "TaLP": ("Airflow left", "wind"),
        "TaRF": ("Airflow right", "wind"),
        "Memory": ("Memory", "memorychip"),
        "Neural": ("Neural Engine", "brain"),
        "Heatsink": ("Heatsink", "square.stack.3d.up"),
        "TCHP": ("Charger", "powerplug"),
        "TPDX": ("Power delivery chips", "bolt"),
        "TaLT": ("Thunderbolt left", "cable.connector"),
        "TaRT": ("Thunderbolt right", "cable.connector"),
        "TAOL": ("Ambient air", "wind"),
    ]

    private func sensorRows(_ keys: [String], _ byKey: [String: Sensor]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(keys.compactMap { byKey[$0] }) { s in
                let look = Self.sensorLooks[s.key] ?? (s.name, "thermometer.medium")
                HStack(spacing: 8) {
                    Image(systemName: look.symbol).foregroundStyle(.secondary).frame(width: 20)
                    Text(look.name).lineLimit(1)
                    Spacer(minLength: 8)
                    HeatBar(celsius: s.celsius, color: s.celsius >= 70 ? heatColor(s.celsius) : .secondary).frame(width: 80)
                    Text(formatTemp(s.celsius)).monospacedDigit().frame(width: 46, alignment: .trailing)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Normal text color while cool, yellow from 70°C, red from 90°C.
    private func heatColor(_ celsius: Double) -> Color {
        celsius >= 90 ? .red : celsius >= 70 ? .yellow : .primary
    }

    private var settingsPage: some View {
        page {
            GroupBox { fanSection.padding(4) } label: {
                HStack {
                    Text("Fans")
                    if fans.helperInstalled {
                        InfoButton(text: "Thermal Guard changes the fan speed with a small helper that has admin rights. When the app quits, the fans go back to Auto.\n\n\"Fans to Auto when\" sets when Thermal Guard gives the fans back to macOS. \"Mac sleeps\": when the Mac goes to sleep, for example when you close the lid. \"Screen locks\": also while the screen is locked. \"Never\": the fans always keep your speed. A closed lid with another display in use is not sleep. Afterwards Thermal Guard sets your fan speed again.",
                                   button: ("Stop allowing fan control", { fans.uninstall() }))
                    }
                }
            }
            GroupBox {
                alertSettings.padding(4)
            } label: {
                HStack {
                    Text("Alerts")
                    InfoButton(text: "The alert comes when the CPU stays above the temperature for \(Int(AlertSettings.holdSeconds)) seconds. Then the sound plays.")
                }
            }
            GroupBox("Display and login") { dockSettings.padding(4) }
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Keep Apple Music closed", isOn: bind(\.keepMusicClosed))
                    Toggle("Play Spotify instead", isOn: bind(\.playSpotifyInstead))
                        .disabled(!monitor.keepMusicClosed)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            } label: {
                HStack {
                    Text("Apple Music")
                    InfoButton(text: "macOS opens Apple Music when you press the play key on the keyboard or on headphones and nothing else plays sound. With this on, Thermal Guard closes Apple Music each time it opens. It can then open Spotify and start the music there. macOS asks once if Thermal Guard may control Spotify.")
                }
            }
        }
    }

    @ViewBuilder private var fanSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if fans.helperInstalled {
                HStack {
                    // Same width as the fan names below, so the options line up with the bars.
                    Text("Fan speed").frame(width: 80, alignment: .leading)
                    Picker("Fan speed", selection: bind(\.fanMode)) {
                        ForEach(FanMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: monitor.fanMode) { monitor.applyFanMode() }
                }
                HStack {
                    // The same wording as "Fans to max at" under Alerts. The label is wider than the 80 pt of the
                    // other labels, so the options get the rest of the row.
                    Text("Fans to Auto when").fixedSize()
                    // Fills the row, so the three options have the width of the fan bars below.
                    StretchSegments(options: FansAutoWhen.allCases.map { ($0.rawValue, $0) }, selection: bind(\.fansAutoWhen))
                }
            }
            ForEach(monitor.snapshot.fans) { f in
                HStack(alignment: .top) {
                    Text(Fan.name(index: f.index, count: monitor.snapshot.fans.count))
                        .frame(width: 80, alignment: .leading)
                    if fans.helperInstalled, monitor.fanMode == .fixed {
                        fanSlider(f)
                    } else {
                        RPMBar(rpm: f.rpm, min: f.minRPM, max: f.maxRPM)
                    }
                }
            }
            // `--preview-curve` shows the curve settings in every mode. Used for screenshots.
            if fans.helperInstalled, monitor.fanMode == .curve || CommandLine.arguments.contains("--preview-curve") {
                FanCurveEditor(curve: bind(\.fanCurve), cpu: monitor.cpu, percent: monitor.curvePercent, unit: unit)
                rampSettings
            }
            if !fans.helperInstalled {
                HStack {
                    Button("Allow fan control") { fans.install() }
                    InfoButton(text: "To change the fan speed, Thermal Guard needs your permission. macOS asks for your password once.")
                }
            } else if fans.helperOutdated {
                HStack {
                    Button("Update helper") { fans.install() }
                    InfoButton(text: "The fan helper of this version uses less power. macOS asks for your password once.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var rampSettings: some View {
        HStack(spacing: 6) {
            secondsField("Ramp up", value: bind(\.fanCurve.rampUpSeconds), range: 0...60)
            Spacer().frame(width: 12)
            secondsField("Ramp down", value: bind(\.fanCurve.rampDownSeconds), range: 0...120)
            Spacer()
            Button { monitor.fanCurve = .standard } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(monitor.fanCurve == .standard)
            .accessibilityLabel("Reset the curve")
            InfoButton(text: "Drag the points to set the fan speed for each CPU temperature. 0% is the lowest speed of the fans and 100% the highest. The dashed line is the default curve. The orange dot shows the CPU temperature and the fan speed now.\n\nRamp up is the time for the fans to go from the lowest to the highest speed. Ramp down is the time back. Longer times give slower and quieter changes.\n\nThe arrow icon sets the curve and the times back to the default.")
        }
    }

    /// Shows a label, the seconds and a stepper. It looks the same as the alert temperatures.
    private func secondsField(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 6) {
            Text(label)
            HStack(spacing: 2) {
                Text("\(Int(value.wrappedValue)) s").monospacedDigit().frame(width: 34, alignment: .trailing)
                Stepper(label, value: value, in: range).labelsHidden()
            }
        }
    }

    /// Fits "Fans to max at", the longest label in the alert settings.
    private static let alertLabelWidth: CGFloat = 100
    /// Fits the temperature and its stepper, also in °F.
    private static let alertTemperatureWidth: CGFloat = 66
    private static let alertSpacing: CGFloat = 14

    /// Rows with fixed column widths. The sound menu and the "Fans to max at" control fill the rest.
    /// All rows then end at the right edge.
    private var alertSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            alertRow(.warning, "Warning", color: .yellow, celsius: bind(\.settings.warningCelsius), range: 60...105,
                     sound: bind(\.warningSound))
            alertRow(.critical, "Critical", color: .red, celsius: bind(\.settings.criticalCelsius), range: 60...110,
                     sound: bind(\.criticalSound))
            if fans.helperInstalled {
                HStack(spacing: Self.alertSpacing) {
                    Text("Fans to max at").frame(width: Self.alertLabelWidth, alignment: .leading)
                    StretchSegments(options: MaxFansAt.allCases.map { ($0.rawValue, $0) }, selection: bind(\.maxFansAt))
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func alertRow(_ level: AlertLevel, _ label: String, color: Color, celsius: Binding<Double>, range: ClosedRange<Double>,
                          sound: Binding<String>) -> some View {
        HStack(spacing: Self.alertSpacing) {
            Text(label).foregroundStyle(color).frame(width: Self.alertLabelWidth, alignment: .leading)
            HStack(spacing: 2) {
                Text(unit.format(celsius.wrappedValue)).monospacedDigit()
                Stepper(label, value: celsius, in: range, step: unit.stepInCelsius).labelsHidden()
            }
            .frame(width: Self.alertTemperatureWidth, alignment: .leading)
            SoundPicker(level: level, sound: sound)
            Button { Alerter.playAlert(level, sound: sound.wrappedValue) } label: {
                Image(systemName: "play.circle").font(.system(size: 17))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Play")
        }
    }

    private var dockSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Temperature unit")
                Picker("Temperature unit", selection: bind(\.temperatureUnit)) {
                    ForEach(TemperatureUnit.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Toggle("Show in dock", isOn: bind(\.showInDock))
            Toggle("Open at login", isOn: Binding(get: { monitor.openAtLogin }, set: { monitor.openAtLogin = $0 }))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fanSlider(_ f: Fan) -> some View {
        let value = Binding(get: { monitor.fixedRPM[f.index] ?? f.rpm.rounded() },
                            set: { monitor.fixedRPM[f.index] = $0 })
        return VStack(spacing: 2) {
            Slider(value: value, in: f.minRPM...max(f.maxRPM, f.minRPM + 1), step: 100) { editing in
                if !editing { monitor.applyFanMode() }
            }
            HStack {
                Text("\(Int(f.minRPM))")
                Spacer()
                Text("\(Int(value.wrappedValue)) rpm").foregroundStyle(.primary)
                Spacer()
                Text("\(Int(f.maxRPM))")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

}

/// Shows the sound menu of one alert level. Choosing a sound plays it.
struct SoundPicker: View {
    let level: AlertLevel
    let sound: Binding<String>

    var body: some View {
        StretchPopUp(items: [Alerter.noSound] + Alerter.sounds, selection: sound)
            .onChange(of: sound.wrappedValue) { Alerter.playAlert(level, sound: sound.wrappedValue) }
    }
}

/// A bar filled from 20°C to 100°C.
struct HeatBar: View {
    let celsius: Double
    let color: Color

    var body: some View {
        LevelBar(fraction: (celsius - 20) / 80, color: color)
    }
}

/// A thin bar filled up to `fraction`, from 0 to 1.
struct LevelBar: View {
    let fraction: Double
    let color: Color

    var body: some View {
        let fraction = min(1, max(0, fraction))
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.2))
                RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.8)).frame(width: g.size.width * fraction)
            }
        }
        .frame(height: 6)
    }
}

/// A bar from the fan's min to max speed, filled up to the current speed.
struct RPMBar: View {
    let rpm: Double
    let min: Double
    let max: Double

    var body: some View {
        let fraction = max > min ? Swift.min(1, Swift.max(0, (rpm - min) / (max - min))) : 0
        VStack(spacing: 2) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.2))
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor).frame(width: g.size.width * fraction)
                }
            }
            .frame(height: 6)
            .padding(.top, 6)
            HStack {
                Text("\(Int(min))")
                Spacer()
                Text("\(Int(rpm)) rpm").foregroundStyle(.primary)
                Spacer()
                Text("\(Int(max))")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

/// An info icon that shows a short text when clicked. Tooltips do not appear in a menu bar popover.
struct InfoButton: View {
    let text: String
    /// An optional button under the text, as a title and an action.
    var button: (title: String, action: () -> Void)?
    @State private var isShown = false

    var body: some View {
        Button { isShown.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .popover(isPresented: $isShown, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                if let button {
                    Button(button.title) {
                        isShown = false
                        button.action()
                    }
                }
            }
            .frame(width: 260, alignment: .leading)
            .padding(12)
        }
    }
}

/// One fan icon with its speed percent for each fan, in order from left to right.
struct FanRow: View {
    let fans: [Fan]

    var body: some View {
        HStack(spacing: 24) {
            ForEach(fans) { f in
                HStack(spacing: 6) {
                    Image(systemName: "fan.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                    Text(formatPercent(f.maxRPM > 0 ? min(100, f.rpm / f.maxRPM * 100) : 0))
                        .font(.title3.monospacedDigit())
                        .frame(width: 52, alignment: .leading)  // fits "100%", so the next fan does not move
                }
            }
        }
    }
}
