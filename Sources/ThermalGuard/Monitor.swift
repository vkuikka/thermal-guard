import AppKit
import ServiceManagement
import ThermalGuardCore

/// Lists the tabs of the popover. Data that only one tab shows is read only while that tab is open.
enum WindowTab: String, CaseIterable, Identifiable {
    case status = "Status", sensors = "Sensors", power = "Power", apps = "Apps", settings = "Settings"
    var id: String { rawValue }

}

/// The alert level from which the app sets the fans to max.
enum MaxFansAt: String, CaseIterable, Identifiable {
    case off = "Off", warning = "Warning", critical = "Critical"
    var id: String { rawValue }

    var level: AlertLevel? {
        switch self {
        case .off: nil
        case .warning: .warning
        case .critical: .critical
        }
    }
}

/// When the app gives the fans back to macOS. The saved fan mode is set again when this ends.
enum FansAutoWhen: String, CaseIterable, Identifiable {
    /// The app keeps the fan mode always. During sleep the SMC keeps the last speed.
    case never = "Never"
    /// From the moment the Mac starts to sleep, for example when the lid closes with no other display in use.
    /// A closed lid with another display in use is not sleep, and the fans keep their mode.
    case sleep = "Mac sleeps"
    /// Also while the screen is locked or another user is logged in.
    case lock = "Screen locks"
    var id: String { rawValue }
}

/// Time range of the charts. One setting for both charts.
enum ChartRange: Int, CaseIterable, Identifiable {
    case fiveMinutes = 300, fifteenMinutes = 900, oneHour = 3600, sixHours = 21600
    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }
    var label: String {
        switch self {
        case .fiveMinutes: "5 min"
        case .fifteenMinutes: "15 min"
        case .oneHour: "1 h"
        case .sixHours: "6 h"
        }
    }
    var title: String {
        switch self {
        case .fiveMinutes: "last 5 minutes"
        case .fifteenMinutes: "last 15 minutes"
        case .oneHour: "last hour"
        case .sixHours: "last 6 hours"
        }
    }
}

/// What Claude says an app or process is. `answer` and `error` are nil while Claude answers.
struct Explanation: Identifiable {
    let id = UUID()
    let name: String
    let path: String
    var answer: ClaudeCLI.Answer?
    var error: String?
}

struct Sample: Identifiable {
    let date: Date
    let cpu: Double
    let speedPercent: Double?
    /// True when `speedPercent` is the speed of the efficiency cores, because the performance cores did not run.
    var efficiencyOnly = false
    var id: Date { date }
}

/// Reads sensors every 2 seconds, keeps a short history, and raises alerts.
@MainActor
final class Monitor: ObservableObject {
    static let interval: TimeInterval = 2
    /// History covers the longest chart range. 6 hours at one reading per 2 s is 10,800 readings.
    static let historyLength = ChartRange.sixHours.seconds

    @Published private(set) var snapshot: Snapshot
    @Published private(set) var history: [Sample] = []
    @Published private(set) var level: AlertLevel = .normal
    @Published var settings: AlertSettings { didSet { evaluator.settings = settings; save() } }
    @Published var maxFansAt: MaxFansAt { didSet { UserDefaults.standard.set(maxFansAt.rawValue, forKey: "maxFansAt") } }
    @Published var fansAutoWhen: FansAutoWhen {
        didSet { UserDefaults.standard.set(fansAutoWhen.rawValue, forKey: "fansAutoWhen") }
    }
    @Published var fanMode: FanMode { didSet { UserDefaults.standard.set(fanMode.rawValue, forKey: "fanMode") } }
    @Published var fanCurve: FanCurve {
        didSet { if let data = try? JSONEncoder().encode(fanCurve) { UserDefaults.standard.set(data, forKey: "fanCurve") } }
    }
    /// Fan speed that the curve has reached, in percent of the fan range. Nil when the curve is off.
    @Published private(set) var curvePercent: Double?
    /// Last rpm that the app set for each fan in Curve mode. The helper is called only when this changes.
    private var curveRPM: [Int: Double] = [:]
    private var curveDate: Date?
    @Published var warningSound: String {
        didSet { UserDefaults.standard.set(warningSound, forKey: "warningSound"); alerter.warningSound = warningSound }
    }
    @Published var criticalSound: String {
        didSet { UserDefaults.standard.set(criticalSound, forKey: "criticalSound"); alerter.criticalSound = criticalSound }
    }
    @Published var temperatureUnit = TemperatureUnit.current {
        didSet {
            TemperatureUnit.current = temperatureUnit
            if showInDock { DockIcon.update(cpu: cpu, level: level, force: true) }
            onTick?()
        }
    }
    @Published var chartRange = ChartRange(rawValue: UserDefaults.standard.integer(forKey: "chartRange")) ?? .fifteenMinutes {
        didSet { UserDefaults.standard.set(chartRange.rawValue, forKey: "chartRange") }
    }
    @Published var showInDock: Bool {
        didSet { UserDefaults.standard.set(showInDock, forKey: "showInDock"); applyShowInDock() }
    }
    /// Closes Apple Music each time it opens.
    @Published var keepMusicClosed: Bool {
        didSet { UserDefaults.standard.set(keepMusicClosed, forKey: "keepMusicClosed"); applyMusicBlocker() }
    }
    /// Plays Spotify each time Apple Music is closed that way.
    @Published var playSpotifyInstead: Bool {
        didSet { UserDefaults.standard.set(playSpotifyInstead, forKey: "playSpotifyInstead"); applyMusicBlocker() }
    }
    func applyMusicBlocker() { MusicBlocker.set(on: keepMusicClosed, playSpotify: playSpotifyInstead) }
    var onTick: (() -> Void)?
    /// Apps that use the most CPU. Updated only while someone looks at them, because `ps` is slow.
    @Published private(set) var topApps: [AppUsage] = []
    /// Path of the `claude` command while Claude Code is installed and logged in. The Apps page then shows a button on
    /// each row that asks Claude what the app is. The app checks at launch and after each wake, not at other times.
    @Published private(set) var claudePath: String?
    private var isCheckingClaude = false
    /// The answer of Claude to "what is this app". There is at most one. It is removed when the popover closes.
    @Published private(set) var explanations: [Explanation] = []
    /// Set by the app delegate. True while the popover is open.
    var isPopoverShown: () -> Bool = { false }
    private var tickCount = 0
    /// `ThermalGuard --tab Sensors` opens the popover on that tab. Used for screenshots.
    @Published var tab: WindowTab = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--tab"), i + 1 < a.count else { return .status }
        return WindowTab(rawValue: a[i + 1]) ?? .status
    }()
    /// Speed of each fan in Fixed mode, by fan index.
    @Published var fixedRPM: [Int: Double] {
        didSet { UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: fixedRPM.map { (String($0.key), $0.value) }), forKey: "fixedRPM") }
    }

    let fans = FanController()
    private let alerter = Alerter()
    private var evaluator: AlertEvaluator
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    /// True while this app has fans in manual mode. On quit, the app then sets the fans to Auto.
    private var appSetManual = false
    /// True while an alert has set the fans to max.
    private var forcedMax = false
    /// True from the start of sleep until the Mac is fully awake.
    private var asleep = false
    /// True while the lid is closed and the Mac will sleep. False while the lid is closed with another display in use.
    private var lidClosed = false
    private let lid = LidWatcher()
    private let chargerWatcher = ChargerWatcher()
    /// While this is true the fans are on Auto and the app does not change them.
    private var fansPaused: Bool {
        switch fansAutoWhen {
        case .never: false
        case .sleep: asleep || lidClosed
        case .lock: asleep || lidClosed || screenLocked
        }
    }
    /// True while the screen is locked or another user is logged in.
    private var screenLocked = false
    /// For `--test-lock`: the lock state that `isScreenLocked` gives, in place of the real one.
    private var simulatedLocked: Bool?
    /// For testing alerts: `ThermalGuard --simulate-cpu 99`. `--test-banner` changes it while the app is open.
    /// For `--test-banner`: the macOS heat level for the alerts, in place of the real one.
    var simulatedPressure: ThermalPressure?
    var simulatedCPU: Double? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--simulate-cpu"), i + 1 < a.count else { return nil }
        return Double(a[i + 1])
    }()

    /// For testing the speed of the efficiency cores: `ThermalGuard --simulate-efficiency-cores 20` ignores the speed
    /// of the performance cores from 20 s after launch on.
    private let ignoreFastCoresFrom: Date? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--simulate-efficiency-cores"), i + 1 < a.count, let s = Double(a[i + 1]) else { return nil }
        return Date().addingTimeInterval(s)
    }()

    /// `ThermalGuard --log` prints each reading to stdout.
    let logReadings = CommandLine.arguments.contains("--log")

    /// Speed readings of the last 30 seconds. On Intel one reading is noisy because an idle core needs time to speed
    /// up. On Apple silicon a reading is low when the performance cores had only light work.
    private var recentSpeed: [SpeedReading] = []
    /// Highest CPU speed in the last 30 seconds, in percent of the normal top speed.
    @Published private(set) var cpuSpeedPercent: Double?
    /// True when the efficiency cores were busy longer than the performance cores in the last 30 seconds.
    /// `cpuSpeedPercent` is then the speed of the efficiency cores in percent of their top speed.
    @Published private(set) var speedFromEfficiencyCores = false
    /// The last power reading. The app reads the power together with the speed.
    @Published private(set) var power: [PowerReading] = []
    /// The last three readings of the rest of the Mac, before the median.
    private var recentRest: [Double] = []
    /// The highest power of each part that the app has seen. Saved between launches.
    @Published private(set) var powerPeaks: PowerPeaks
    /// The last battery reading. Nil on a Mac without a battery.
    @Published private(set) var battery: BatteryReading?
    /// The connected charger. Nil when none is connected.
    @Published private(set) var charger: ChargerReading?
    /// The USB-C ports, from the helper. Nil before the first reading and when the helper cannot read them.
    @Published private(set) var usbPorts: [UsbPort]?
    /// The charge limit that macOS has set, read while the battery does not charge.
    @Published var chargeHold: ChargeHold?
    /// The USB-C port number that macOS uses for each port chip, by chip number. It does not change, so the app reads
    /// it once.
    private(set) lazy var usbCNumbers: [Int: Int] = Demo.isOn ? [:] : UsbPorts.usbCNumbers()
    /// The USB devices that are not built in, also those behind hubs.
    @Published private(set) var usbDevices: [UsbDevice] = []
    /// The error of the last port reading.
    @Published private(set) var portError: String?
    /// Why the last swap on a port failed, by port number. Kept until the device is unplugged.
    @Published private(set) var swapErrors: [Int: String] = [:]
    /// True while a power swap runs.
    @Published private(set) var swappingPort: Int?
    /// The charge limit that the user chose, in percent. Nil until the user chooses one: the app then does not change
    /// the limit, which another app may have set.
    @Published var chargeLimit: Int? {
        didSet {
            UserDefaults.standard.set(chargeLimit, forKey: "chargeLimit")
            lastLimitWrite = nil
            applyChargeLimit()
        }
    }
    /// The charge limit in the SMC. Nil on a Mac without the key. It is in the chip's percent; see `batteryScale`.
    @Published private(set) var smcChargeLimit: Int?
    /// The percent that macOS shows divided by the battery chip's percent, from the last reading where it was known.
    /// The app shows macOS's percent and converts the charge limit with this ratio. Saved, because it is not known
    /// while macOS shows 100%.
    @Published private(set) var batteryScale: Double = UserDefaults.standard.object(forKey: "batteryScale") as? Double ?? 1
    /// The charge limit of macOS on Apple silicon, with the choices that macOS accepts. Nil on Intel and on macOS
    /// before 26.4. macOS keeps it, so the app does not save it.
    @Published private(set) var macOSChargeLimit: MacOSChargeLimit.State?
    /// The charge limit in the percent that macOS shows.
    var shownChargeLimit: Int? {
        if let m = macOSChargeLimit { return m.limit }
        return chargeLimit ?? smcChargeLimit.map { ChargeLimit.shown(smcValue: $0, scale: batteryScale) }
    }
    /// The limits that the user can choose on the battery bar.
    var chargeLimitChoices: [Int] { macOSChargeLimit?.choices ?? ChargeLimit.choices }
    /// True when setting the limit needs the helper: on Intel, where the limit is in the SMC.
    var chargeLimitNeedsHelper: Bool { macOSChargeLimit == nil }
    @Published private(set) var chargeLimitError: String?
    private var lastLimitWrite: Date?
    /// The times when a charger disconnected in the last hour.
    @Published private(set) var chargerDisconnects: [Date] = []
    static let disconnectWindow: TimeInterval = 3600
    /// The total power of the Mac in the last 2 minutes.
    private var recentUse: [(date: Date, watts: Double)] = []
    /// The average of `recentUse`.
    @Published private(set) var averageUseWatts: Double?

    let stressTest = StressTest()
    /// Runs the Neural Engine with nothing else, to find its temperature sensors. The "Find sensor" button on the
    /// Sensors tab starts it, on chips where the app knows no Neural Engine keys.
    let sensorSearch = StressTest(steps: [.idle, .neuralEngine])
    /// When the search for the Neural Engine's sensors ends. Nil while no search runs.
    @Published private(set) var sensorSearchEnds: Date?
    /// True when the last search found no sensor.
    @Published private(set) var sensorSearchFailed = false
    private var searchStep: StressTest.Step?
    /// When the step of the stress test or the search that runs now started.
    private var stepStarted: Date?
    /// The step of the stress test that runs now. Nil when no test runs.
    @Published private(set) var stressStep: StressTest.Step?
    @Published private(set) var stressStepEnds: Date?
    /// Why the last stress test ended early, or nil.
    @Published private(set) var stressStopReason: String?
    /// True after the first stress test on this Mac.
    @Published private(set) var stressTestDone = UserDefaults.standard.bool(forKey: "stressTestDone")
    /// Readings of all temperature keys during the stress test, to find the Neural Engine's sensors.
    private var neuralFinder = NeuralEngineFinder()
    /// Normal top speed, learned from readings while the CPU is cool. Intel only.
    @Published private(set) var speedReference: SpeedReference
    /// The speed that counts as 100%. On Intel, the CPU's top turbo speed until the app has learned the normal top
    /// speed. On Apple silicon, the top speed in the chip's table.
    var referenceGHz: Double? { CPUSpeed.learnsTopSpeed ? speedReference.ghz ?? CPUSpeed.maxGHz : CPUSpeed.maxGHz }
    /// The app shows the CPU speed only where it can measure it, and in demo mode for screenshots.
    var showsSpeed: Bool { CPUSpeed.canMeasure || Demo.isOn }

    /// `--simulate-from 10` makes `--simulate-cpu` start 10 s after launch. Used to check a warning that starts
    /// while the popover is open.
    private let simulateFrom: Date? = {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--simulate-from"), i + 1 < a.count, let s = Double(a[i + 1]) else { return nil }
        return Date().addingTimeInterval(s)
    }()

    var cpu: Double? {
        if let simulatedCPU, simulateFrom.map({ Date() >= $0 }) ?? true { return simulatedCPU }
        return snapshot.cpuCelsius
    }

    init() {
        var s = AlertSettings()
        if let data = UserDefaults.standard.data(forKey: "alertSettings"),
           let saved = try? JSONDecoder().decode(AlertSettings.self, from: data) { s = saved }
        settings = s
        evaluator = AlertEvaluator(settings: s)
        maxFansAt = UserDefaults.standard.string(forKey: "maxFansAt").flatMap(MaxFansAt.init) ?? .critical
        fansAutoWhen = UserDefaults.standard.string(forKey: "fansAutoWhen").flatMap(FansAutoWhen.init) ?? .lock
        showInDock = UserDefaults.standard.object(forKey: "showInDock") as? Bool ?? false
        keepMusicClosed = UserDefaults.standard.bool(forKey: "keepMusicClosed")
        playSpotifyInstead = UserDefaults.standard.bool(forKey: "playSpotifyInstead")
        warningSound = UserDefaults.standard.string(forKey: "warningSound") ?? "Ping"
        criticalSound = UserDefaults.standard.string(forKey: "criticalSound") ?? "Sosumi"
        if let data = UserDefaults.standard.data(forKey: "powerPeaks"),
           let saved = try? JSONDecoder().decode(PowerPeaks.self, from: data) {
            powerPeaks = saved
        } else {
            powerPeaks = PowerPeaks()
        }
        // `--forget-neural-keys` makes the app act as on a chip where it knows no Neural Engine keys.
        if CommandLine.arguments.contains("--forget-neural-keys") {
            SMCReader.ignoresChipNeuralKeys = true
            UserDefaults.standard.removeObject(forKey: "neuralEngineKeys")
        }
        // Keys saved on another Mac, for example after a migration, may not be on this one.
        let neuralKeys = UserDefaults.standard.stringArray(forKey: "neuralEngineKeys") ?? []
        SMCReader.foundNeuralKeys = neuralKeys.filter(SMCReader.temperatureKeys.contains)
        if let data = UserDefaults.standard.data(forKey: "speedReference"),
           let saved = try? JSONDecoder().decode(SpeedReference.self, from: data) {
            speedReference = saved
        } else {
            speedReference = SpeedReference()
        }
        snapshot = Demo.isOn ? Demo.snapshot(now: Date(), curve: Demo.curve) : SMCReader.snapshot()
        // The app sets the fans to Auto on quit. On launch it sets the saved mode again in `start()`.
        fanMode = UserDefaults.standard.string(forKey: "fanMode").flatMap(FanMode.init) ?? .auto
        chargeLimit = UserDefaults.standard.object(forKey: "chargeLimit") as? Int
        let savedRPM = UserDefaults.standard.dictionary(forKey: "fixedRPM") as? [String: Double] ?? [:]
        fixedRPM = Dictionary(uniqueKeysWithValues: savedRPM.compactMap { k, v in Int(k).map { ($0, v) } })
        if let data = UserDefaults.standard.data(forKey: "fanCurve"),
           let saved = try? JSONDecoder().decode(FanCurve.self, from: data) {
            fanCurve = saved
        } else {
            fanCurve = .standard
        }
        if Demo.isOn {
            fanCurve = Demo.curve
            history = Demo.history
            cpuSpeedPercent = Demo.speedPercent
            powerPeaks = Demo.powerPeaks
        }
    }

    func start() {
        checkClaude()
        // Without this, App Nap slows the app when the popover is closed. Alerts then come late
        // and the CPU speed reads too low.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Watching CPU temperature")
        alerter.warningSound = warningSound
        alerter.criticalSound = criticalSound
        alerter.requestPermission()
        readOpenAtLogin()
        if fanMode != .auto {
            if fans.helperInstalled { applyFanMode() } else { fanMode = .auto }
        }
        // The lid message comes at once when the lid closes. Sleep starts some seconds later.
        lid.onChange = { [weak self] closed in self?.lidChanged(closed: closed) }
        lid.start()
        chargerWatcher.onChange = { [weak self] connected in
            guard let self else { return }
            if !connected {
                let now = Date()
                chargerDisconnects = chargerDisconnects.filter { now.timeIntervalSince($0) < Self.disconnectWindow } + [now]
                charger = nil
            }
        }
        if !Demo.isOn { chargerWatcher.start() }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willSleep() }
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.didWake() }
        }
        let center = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenLockChanged(locked: locked) }
            }
        }
        screenLocked = isScreenLocked
        tick()
        let t = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Reads the sensors on a background queue. The SMC code is not thread safe. All reads after
    /// launch use this one queue.
    /// All reads of the SMC go through this queue.
    static let readQueue = DispatchQueue(label: "sensor reads", qos: .userInitiated)
    private var isReading = false

    func tick() {
        if Demo.isOn { apply(Demo.snapshot(now: Date(), curve: fanCurve)); return }
        guard !isReading else { return }
        isReading = true
        let visible = isPopoverShown()
        let all = visible && tab == .sensors
        // On Intel the speed test keeps a core busy for about 11 ms, and the fans take about 4 ms. While the
        // popover is closed, they are read every 10 s. The temperature is read every 2 s. On Apple silicon a speed
        // reading covers all the time since the reading before, so the 10 s do not miss a speed.
        let running = stressStep ?? searchStep
        let full = visible || tickCount % 5 == 0 || running != nil
        let knownFans = full ? nil : snapshot.fans
        let step = SMCReader.isAppleSilicon ? running : nil
        let secondsIntoStep = stepStarted.map { -$0.timeIntervalSinceNow } ?? 0
        Self.readQueue.async {
            let s = SMCReader.snapshot(allSensors: all, measureSpeed: full, fans: knownFans)
            let temperatures = step == nil ? nil : SMCReader.temperatures()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.isReading = false
                    // A reading while the popover is closed has only the CPU sensor. It updates that sensor in the last
                    // full list. With the short list, the Sensors page opened at a smaller height and grew when all
                    // sensors were read. When the alert banner appeared at the same time, the popover took the small
                    // height for a moment and cut off the page.
                    self.apply(all ? s : s.with(sensors: Snapshot.merge(s.sensors, into: self.snapshot.sensors)))
                    if let step, let temperatures, (self.stressStep ?? self.searchStep) == step {
                        let watts = s.power.first { $0.part == "Neural Engine" }?.watts
                        self.neuralFinder.add(temperatures, step: step, secondsIntoStep: secondsIntoStep, neuralWatts: watts)
                    }
                }
            }
        }
    }

    private func apply(_ new: Snapshot) {
        let visible = isPopoverShown()
        snapshot = new
        let now = snapshot.date
        if var reading = snapshot.speed {
            if let from = ignoreFastCoresFrom, now >= from {
                reading.ghz = nil
                reading.busySeconds = 0
            }
            recentSpeed.append(reading)
            if CPUSpeed.learnsTopSpeed, let ghz = reading.ghz, let c = snapshot.cpuCelsius {
                let before = speedReference.ghz
                speedReference.add(ghz: ghz, cpuCelsius: c)
                if let data = try? JSONEncoder().encode(speedReference) { UserDefaults.standard.set(data, forKey: "speedReference") }
                if speedReference.ghz != before { recentSpeed = [reading] }
            }
        }
        recentSpeed.removeAll { now.timeIntervalSince($0.date) > CPUSpeed.window }
        // In demo mode the speed is made up and set in `init`.
        if !Demo.isOn {
            let shown = CPUSpeed.shown(recentSpeed, now: now, maxGHz: referenceGHz, efficiencyMaxGHz: CPUSpeed.efficiencyMaxGHz)
            cpuSpeedPercent = shown.percent
            speedFromEfficiencyCores = shown.efficiency
        }
        if !snapshot.power.isEmpty {
            var readings = snapshot.power
            if let r = readings.first(where: { $0.part == PowerMeter.rest }) {
                recentRest = Array((recentRest + [r.watts]).suffix(3))
                readings = PowerMeter.withRest(readings, rest: PowerMeter.median(recentRest) ?? r.watts)
            }
            power = readings
            if !Demo.isOn, powerPeaks.add(power) { savePowerPeaks() }
        }
        // The app reads the charger together with the battery. Without a battery reading, it did not read either.
        if let b = snapshot.battery {
            battery = b
            charger = snapshot.charger
            if let scale = b.macOSScale, abs(scale - batteryScale) > 0.002 {
                batteryScale = scale
                UserDefaults.standard.set(scale, forKey: "batteryScale")
            }
            let hold = !Demo.isOn && !b.onBattery && !b.charging ? ChargeHold.read() : nil
            if hold != chargeHold { chargeHold = hold }
            if SMCReader.isAppleSilicon {
                let m = Demo.isOn || isSettingMacOSLimit ? macOSChargeLimit : MacOSChargeLimit.read()
                if m != macOSChargeLimit { macOSChargeLimit = m }
            } else {
                let limit = Demo.isOn ? nil : ChargeLimit.read()
                if limit != smcChargeLimit { smcChargeLimit = limit }
                applyChargeLimit()
            }
        }
        if let total = snapshot.power.first(where: { $0.part == PowerMeter.total })?.watts {
            recentUse.append((now, total))
            recentUse.removeAll { now.timeIntervalSince($0.date) > 120 }
            averageUseWatts = recentUse.map(\.watts).reduce(0, +) / Double(recentUse.count)
        }
        if stressStep != nil, let cpu {
            if cpu >= settings.warningCelsius {
                stopStressTest(reason: "Stopped at \(formatTemp(cpu)), the warning temperature.")
            } else if snapshot.pressure >= .moderate {
                stopStressTest(reason: "Stopped because macOS raised the heat level to \(snapshot.pressure.label).")
            }
        }
        if searchStep != nil, let cpu, cpu >= settings.warningCelsius || snapshot.pressure >= .moderate {
            sensorSearch.stop()
        }
        if let cpu {
            history.append(Sample(date: now, cpu: cpu, speedPercent: cpuSpeedPercent, efficiencyOnly: speedFromEfficiencyCores))
        }
        while let first = history.first, now.timeIntervalSince(first.date) > Self.historyLength { history.removeFirst() }

        let old = level
        level = evaluator.update(cpu: cpu, pressure: simulatedPressure ?? snapshot.pressure, now: now)
        // `--test-banner` changes the level many times. It plays no sounds and does not change the fans.
        if level != old, !BannerTest.isOn { alerter.levelChanged(from: old, to: level, cpu: cpu, pressure: snapshot.pressure) }
        // Without the alert, the test still opens the popover at Critical, as the alert does.
        if level != old, BannerTest.isOn, level == .critical { NSNotification.Name.criticalHeat.post() }
        if !BannerTest.isOn { alerter.remindIfNeeded(level: level, cpu: cpu, pressure: snapshot.pressure) }
        if showInDock { DockIcon.update(cpu: cpu, level: level) }
        tickCount += 1
        if tickCount % 2 == 0, visible, tab == .apps { refreshTopApps() }
        if tickCount % 2 == 0, visible, tab == .power { refreshPorts(); refreshUsbDevices() }
        if let first = chargerDisconnects.first, now.timeIntervalSince(first) >= Self.disconnectWindow {
            chargerDisconnects.removeAll { now.timeIntervalSince($0) >= Self.disconnectWindow }
        }
        if logReadings {
            let watts = snapshot.power.map { "\($0.part.replacingOccurrences(of: " ", with: "_"))=\(String(format: "%.2f", $0.watts))W" }
            let busy = snapshot.speed.map { String(format: " busy=%.2f/%.2f", $0.busySeconds, $0.efficiencyBusySeconds) } ?? ""
            print("\(now) cpu=\(formatTemp(cpu)) speed=\(formatPercent(cpuSpeedPercent))\(speedFromEfficiencyCores ? "(efficiency)" : "") ghz=\(snapshot.cpuGHz.map { String(format: "%.2f", $0) } ?? "--")\(busy) ref=\(referenceGHz.map { String(format: "%.1f", $0) } ?? "--") heat=\(snapshot.pressure.label) level=\(level) \(watts.joined(separator: " "))")
            fflush(stdout)
        }
        onTick?()

        // During sleep the Mac wakes for short times with the lid closed, and this timer fires then.
        if fansPaused {
            // macOS does not always tell that the sleep ended: when the lid opens before the sleep has started,
            // no wake notification comes. So the app also looks at the lid, the display and the lock.
            guard !lid.isClosed, CGDisplayIsAsleep(CGMainDisplayID()) == 0 else { return }
            asleep = false
            lidClosed = false
            screenLocked = isScreenLocked
            if fansPaused { return }
            resumeFans("lid open and display on")
        }
        if fanMode == .curve, !forcedMax { followCurve() }

        // The fans stay at max until the alert ends, also when the level goes from Critical to Warning.
        if let at = maxFansAt.level, level >= at, fans.helperInstalled, !BannerTest.isOn, !forcedMax, fanMode != .max {
            fans.max()
            forcedMax = true
            appSetManual = true
        } else if forcedMax, level == .normal || maxFansAt == .off {
            forcedMax = false
            applyFanMode()
        }
    }

    private func savePowerPeaks() {
        if let data = try? JSONEncoder().encode(powerPeaks) { UserDefaults.standard.set(data, forKey: "powerPeaks") }
    }

    func startStressTest() {
        guard stressStep == nil, sensorSearchEnds == nil, !Demo.isOn else { return }
        stressStopReason = nil
        neuralFinder = NeuralEngineFinder()
        stressTest.start { [weak self] step in
            MainActor.assumeIsolated { self?.stressStepChanged(step) }
        }
    }

    func stopStressTest(reason: String? = nil) {
        guard stressStep != nil else { return }
        stressStopReason = reason
        stressTest.stop()
    }

    /// Starts the search for the Neural Engine's temperature sensors: a few seconds idle, then the Neural Engine at
    /// full load. It takes 12 s.
    func findNeuralEngineSensors() {
        guard SMCReader.isAppleSilicon, stressStep == nil, sensorSearchEnds == nil, !Demo.isOn else { return }
        sensorSearchFailed = false
        neuralFinder = NeuralEngineFinder()
        sensorSearchEnds = Date().addingTimeInterval(sensorSearch.seconds)
        sensorSearch.start { [weak self] step in
            MainActor.assumeIsolated { self?.searchStepChanged(step) }
        }
    }

    private func searchStepChanged(_ step: StressTest.Step?) {
        searchStep = step
        stepStarted = step == nil ? nil : Date()
        if step == nil {
            sensorSearchEnds = nil
            sensorSearchFailed = !useNeuralEngineKeys()
        }
    }

    private func stressStepChanged(_ step: StressTest.Step?) {
        stressStep = step
        stepStarted = step == nil ? nil : Date()
        stressStepEnds = step.map { Date().addingTimeInterval(stressTest.seconds(of: $0)) }
        if step == nil {
            stressTestDone = true
            UserDefaults.standard.set(true, forKey: "stressTestDone")
            useNeuralEngineKeys()
        }
    }

    /// After a stress test or a search, uses the Neural Engine sensors that it found. Returns true if it found any.
    @discardableResult
    private func useNeuralEngineKeys() -> Bool {
        guard let keys = neuralFinder.keys() else {
            if logReadings, SMCReader.isAppleSilicon { print("neural engine keys: readings not enough to tell"); fflush(stdout) }
            return false
        }
        if logReadings {
            print("neural engine keys: \(keys.isEmpty ? "none" : keys.joined(separator: " ")), from \(neuralFinder.neuralReadings.count) + \(neuralFinder.otherReadings.count) readings, \(String(format: "%.2f", neuralFinder.neuralWatts)) W")
            fflush(stdout)
        }
        guard !keys.isEmpty else { return false }
        SMCReader.foundNeuralKeys = keys
        UserDefaults.standard.set(keys, forKey: "neuralEngineKeys")
        return true
    }

    /// Forgets the highest power values. The current power becomes the new highest.
    func resetPowerPeaks() {
        powerPeaks = PowerPeaks()
        powerPeaks.add(power)
        if !Demo.isOn { savePowerPeaks() }
    }

    private var isReadingApps = false
    private var isReadingPorts = false

    /// Reads the USB-C ports with the helper, on a background queue.
    func refreshPorts() {
        guard !Demo.isOn, fans.helperInstalled, !fans.helperOutdated, !isReadingPorts, swappingPort == nil else { return }
        isReadingPorts = true
        DispatchQueue.global(qos: .userInitiated).async {
            let r = FanController.runHelper(["ports"])
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.isReadingPorts = false
                    if let e = r.error {
                        self.usbPorts = nil
                        self.portError = e.isEmpty ? "Could not read the USB-C ports." : e
                    } else {
                        let ports = UsbPorts.parse(r.output)
                        self.usbPorts = ports
                        self.portError = nil
                        let connected = Set(ports.filter(\.connected).map(\.number))
                        self.swapErrors = self.swapErrors.filter { connected.contains($0.key) }
                    }
                }
            }
        }
    }

    /// Lists the USB devices from the I/O Registry on a background queue. It needs no helper.
    func refreshUsbDevices() {
        guard !Demo.isOn else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let devices = UsbDevices.read()
            DispatchQueue.main.async { MainActor.assumeIsolated { if self.usbDevices != devices { self.usbDevices = devices } } }
        }
    }

    /// Asks the port to change the power direction. The Mac gives power to the device, or takes power from it.
    func setPower(port: Int, macGivesPower: Bool) {
        guard swappingPort == nil else { return }
        swappingPort = port
        swapErrors[port] = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let r = FanController.runHelper(["power", String(port), macGivesPower ? "give" : "take"])
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.swappingPort = nil
                    if let e = r.error { self.swapErrors[port] = e.isEmpty ? "Could not change the direction." : e }
                    self.refreshPorts()
                }
            }
        }
    }

    /// Sets the charge limit that the user chose on the battery bar: in macOS on Apple silicon, in the SMC on Intel.
    func setChargeLimit(_ percent: Int) {
        guard macOSChargeLimit != nil else { chargeLimit = percent; return }
        isSettingMacOSLimit = true
        DispatchQueue.global(qos: .userInitiated).async {
            let error = MacOSChargeLimit.set(percent)
            let now = MacOSChargeLimit.read()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.isSettingMacOSLimit = false
                    self.macOSChargeLimit = now
                    self.chargeLimitError = error
                }
            }
        }
    }
    /// True while the app sets the limit in macOS. The readings then do not show the old limit.
    private var isSettingMacOSLimit = false

    /// Writes the chosen charge limit when the SMC has another one, for example after a restart. At most once a
    /// minute, so a failing write does not ask the helper on every reading. A difference of 1 from a small change of
    /// `batteryScale` is written only after the user chose a limit, so that the value does not change back and forth.
    func applyChargeLimit() {
        guard let chosen = chargeLimit, let have = smcChargeLimit, fans.helperInstalled, !fans.helperOutdated
        else { return }
        let want = ChargeLimit.smcValue(forShown: chosen, scale: batteryScale)
        guard want != have, lastLimitWrite == nil || abs(want - have) > 1 || have == 100 else { return }
        if let last = lastLimitWrite, Date().timeIntervalSince(last) < 60 { return }
        lastLimitWrite = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = FanController.runHelper(["charge-limit", String(want)])
            let now = ChargeLimit.read()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.smcChargeLimit = now
                    self.chargeLimitError = r.error.map { $0.isEmpty ? "Could not set the charge limit." : $0 }
                }
            }
        }
    }

    /// Runs `ps` on a background queue. It takes about 200 ms.
    func refreshTopApps() {
        if Demo.isOn { topApps = Demo.apps; return }
        guard !isReadingApps else { return }
        isReadingApps = true
        DispatchQueue.global(qos: .userInitiated).async {
            let apps = ProcessList.sample()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.isReadingApps = false
                    self.topApps = apps
                }
            }
        }
    }

    /// Checks in the background that Claude Code is installed and logged in. Without Claude Code this only looks for
    /// the file. With it, `claude auth status` takes about 0.3 s.
    func checkClaude() {
        guard !isCheckingClaude, !Demo.isOn else { return }
        isCheckingClaude = true
        DispatchQueue.global(qos: .utility).async {
            let path = ClaudeCLI.find().flatMap { ClaudeCLI.isLoggedIn(claude: $0) ? $0 : nil }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.isCheckingClaude = false
                    if self.claudePath != path { self.claudePath = path }
                    if self.logReadings { print("claude check: \(path ?? "not installed or not logged in")"); fflush(stdout) }
                }
            }
        }
    }

    /// Asks Claude what the app is. The app keeps the name and path. The answer then stays after the app leaves the list.
    func explain(_ app: AppUsage) {
        if let i = explanations.firstIndex(where: { $0.name == app.name }) {
            let e = explanations.remove(at: i)
            explanations.insert(e, at: 0)
            if e.error == nil { return }
        }
        explanations.removeAll { $0.name == app.name }
        var e = Explanation(name: app.name, path: app.path)
        e.answer = Self.isThisApp(app) ? ClaudeCLI.thermalGuard : savedAnswers[app.path]
        explanations.insert(e, at: 0)
        // Only the newest answer is shown. Two answers and the app list made the popover taller than the screen.
        explanations = Array(explanations.prefix(1))
        guard e.answer == nil, let claude = claudePath else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let r = ClaudeCLI.explain(name: e.name, path: e.path, claude: claude)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let i = self.explanations.firstIndex(where: { $0.id == e.id }) else { return }
                    switch r {
                    case .success(let answer):
                        self.explanations[i].answer = answer
                        self.saveAnswer(answer, path: e.path)
                    case .failure(let f): self.explanations[i].error = f.message
                    }
                }
            }
        }
    }

    /// True for the row of Thermal Guard. Its answer is written in the app.
    static func isThisApp(_ app: AppUsage) -> Bool { app.appPath == Bundle.main.bundlePath }

    /// Answers of Claude by program path, kept on disk. A second question about the same program is then answered at
    /// once. They are not shown until the user asks again.
    private var savedAnswers: [String: ClaudeCLI.Answer] = {
        guard let data = UserDefaults.standard.data(forKey: "claudeAnswers") else { return [:] }
        return (try? JSONDecoder().decode([String: ClaudeCLI.Answer].self, from: data)) ?? [:]
    }()

    private func saveAnswer(_ answer: ClaudeCLI.Answer, path: String) {
        if savedAnswers.count >= 200 { savedAnswers.removeAll() }
        savedAnswers[path] = answer
        if let data = try? JSONEncoder().encode(savedAnswers) { UserDefaults.standard.set(data, forKey: "claudeAnswers") }
    }

    func removeExplanation(_ id: UUID) { explanations.removeAll { $0.id == id } }
    /// Removes the answer. An answer that comes after this is dropped, because its id is gone.
    func popoverClosed() {
        if !explanations.isEmpty { explanations = [] }
    }

    /// Called when a tab page is shown. Reads the data of the page now, so it does not wait for the next reading.
    func pageOpened(_ tab: WindowTab) {
        switch tab {
        case .sensors:
            if Demo.isOn { return }
            Self.readQueue.async {
                // The power and the speed are read on each tick. A reading here would take a part of that time.
                let s = SMCReader.snapshot(allSensors: true, measureSpeed: false)
                DispatchQueue.main.async { MainActor.assumeIsolated { if self.tab == .sensors { self.snapshot = s } } }
            }
        case .apps: refreshTopApps()
        case .power: refreshPorts(); refreshUsbDevices()
        case .status, .settings: break
        }
    }

    /// Moves the fans toward the speed of the curve for the current temperature, at the ramp speed.
    private func followCurve() {
        guard let cpu, !snapshot.fans.isEmpty else { return }
        let now = snapshot.date
        let seconds = curveDate.map { now.timeIntervalSince($0) } ?? 0
        curveDate = now
        // The curve starts from the speed the fans have now. The change is then smooth.
        let start = curvePercent ?? snapshot.fans.map(\.rangePercent).max() ?? 0
        let percent = fanCurve.ramp(from: start, to: fanCurve.percent(at: cpu), seconds: seconds)
        curvePercent = percent
        // macOS can take the fans back, for example after sleep. Then the speed is written again.
        if snapshot.fans.contains(where: { !$0.isManual }) { curveRPM = [:] }
        for f in snapshot.fans {
            let rpm = f.rpm(percent: percent)
            if curveRPM[f.index] != rpm {
                curveRPM[f.index] = rpm
                fans.set(fan: f.index, rpm: rpm)
                if logReadings { print("curve: cpu \(formatTemp(cpu)), \(Int(percent))%, fan \(f.index) to \(Int(rpm)) rpm"); fflush(stdout) }
            }
        }
    }

    func applyFanMode() {
        curvePercent = nil
        curveRPM = [:]
        curveDate = nil
        switch fanMode {
        case .auto:
            fans.auto()
            appSetManual = false
        case .curve:
            followCurve()
            appSetManual = true
        case .max:
            fans.max()
            appSetManual = true
        case .fixed:
            for f in snapshot.fans {
                fans.set(fan: f.index, rpm: fixedRPM[f.index] ?? f.rpm.rounded())
            }
            appSetManual = true
        }
    }

    /// Gives fan control back to macOS. Called on quit so a low fixed speed does not stay after the app is gone.
    func restoreFans() {
        if appSetManual { fans.autoNow() }
    }

    /// Sets the fans to Auto when the lid closes or the Mac sleeps. A manual speed would stay through the sleep: the
    /// SMC keeps it while the Mac wakes for short times with the lid closed.
    private func pauseFans(_ reason: String) {
        guard fansAutoWhen != .never else { return }
        forcedMax = false
        restoreFans()
        if logReadings { print("\(reason): fans to Auto"); fflush(stdout) }
    }

    /// Sets the saved fan mode again when the lid is open, the Mac is fully awake and the screen is not locked. An alert sets the fans to max
    /// again on the next reading.
    private func resumeFans(_ reason: String) {
        guard !fansPaused else { return }
        if fanMode != .auto, fans.helperInstalled { applyFanMode() }
        if logReadings { print("\(reason): fan mode \(fanMode.rawValue)"); fflush(stdout) }
    }

    func willSleep() {
        if logReadings { print("sleep notification"); fflush(stdout) }
        asleep = true
        pauseFans("sleep")
    }

    func didWake() {
        if logReadings { print("wake notification"); fflush(stdout) }
        asleep = false
        // A lid message can be lost during sleep.
        lidClosed = lid.isClosed
        screenLocked = isScreenLocked
        resumeFans("wake")
        // Claude Code can be installed, logged in or logged out while the Mac sleeps.
        checkClaude()
    }

    /// True while the screen is locked or another user is logged in.
    private var isScreenLocked: Bool {
        if let simulatedLocked { return simulatedLocked }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        let onConsole = session[kCGSessionOnConsoleKey as String] as? Bool ?? true
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false || !onConsole
    }

    /// For `--test-lock`: acts as if the screen is locked or unlocked.
    func simulateLock(_ locked: Bool) {
        simulatedLocked = locked
        screenLockChanged(locked: locked)
    }

    func screenLockChanged(locked: Bool) {
        if logReadings { print("lock message: \(locked ? "locked" : "unlocked")"); fflush(stdout) }
        screenLocked = locked
        guard fansAutoWhen == .lock else { return }
        if locked { pauseFans("screen locked") } else { resumeFans("screen unlocked") }
    }

    /// For `--test-sleep` and `--test-lid`: acts as if the lid is closed or open.
    func simulateLid(closed: Bool) { lid.simulatedClosed = closed }

    func lidChanged(closed: Bool) {
        if logReadings { print("lid message: \(closed ? "closed" : "open")"); fflush(stdout) }
        guard closed != lidClosed else { return }
        lidClosed = closed
        if closed { pauseFans("lid closed") } else { resumeFans("lid open") }
    }

    /// Without a dock icon the app is only in the menu bar.
    func applyShowInDock() {
        NSApp.setActivationPolicy(showInDock ? .regular : .accessory)
        if showInDock { DockIcon.update(cpu: cpu, level: level, force: true) }
    }

    func testAlert() { alerter.levelChanged(from: .normal, to: .warning, cpu: cpu, pressure: snapshot.pressure, test: true) }

    /// Read once at start, because asking macOS takes about 40 ms.
    @Published private var openAtLoginSaved = false

    var openAtLogin: Bool {
        get { openAtLoginSaved }
        set {
            // Demo mode changes no login item.
            if Demo.isOn { openAtLoginSaved = newValue; return }
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch { fans.lastError = "Open at login: \(error.localizedDescription)" }
            openAtLoginSaved = SMAppService.mainApp.status == .enabled
        }
    }

    /// True when the app has no saved settings yet, that is, on the first launch of a new install. Read before the
    /// app saves anything.
    private let isNewInstall = Bundle.main.bundleIdentifier
        .flatMap { UserDefaults.standard.persistentDomain(forName: $0) }?.isEmpty ?? true

    /// Homebrew installs the app to /Applications and `build.sh --install` to ~/Applications. Copies in other
    /// folders, such as dist/, are for testing.
    private static var isInApplicationsFolder: Bool {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        return folder == "/Applications" || folder == home
    }

    /// On the first launch of a new install from an Applications folder, the app turns Open at login on.
    /// An install with settings from an older version keeps its setting, because the user may have turned it off.
    private func readOpenAtLogin() {
        // Demo mode shows the setting of a new install, which is on.
        if Demo.isOn { openAtLoginSaved = true; return }
        let turnOn = isNewInstall && Self.isInApplicationsFolder
        // With a saved setting, the next launch does not count as a new install.
        if turnOn { UserDefaults.standard.set(true, forKey: "openAtLoginByDefault") }
        DispatchQueue.global(qos: .utility).async {
            if turnOn { try? SMAppService.mainApp.register() }
            let on = SMAppService.mainApp.status == .enabled
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.openAtLoginSaved = on
                    if self.logReadings { print("open at login: \(on ? "on" : "off")"); fflush(stdout) }
                }
            }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "alertSettings") }
    }
}
