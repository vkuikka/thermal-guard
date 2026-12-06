import AppKit
import UserNotifications
import ThermalGuardCore

/// Notifications, sounds and dock bounce for alert levels.
@MainActor
final class Alerter: NSObject, UNUserNotificationCenterDelegate {
    /// macOS alert sounds in /System/Library/Sounds.
    static let sounds = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse",
                         "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"]
    static let noSound = "None"
    var warningSound = "Ping"
    var criticalSound = "Sosumi"

    static let reminderInterval: TimeInterval = 3 * 60
    private var lastAlert = Date.distantPast

    func requestPermission() {
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func levelChanged(from old: AlertLevel, to new: AlertLevel, cpu: Double?, pressure: ThermalPressure, test: Bool = false) {
        if Demo.isOn { return }
        let reading = "CPU \(formatTemp(cpu)). macOS heat level: \(pressure.label)."
        switch new {
        case .warning:
            post(title: test ? "Test alert: Mac is getting hot" : "Mac is getting hot",
                 body: "\(reading) Check that the fan vents are not covered.")
            Self.playAlert(.warning, sound: warningSound)
            NSApp.requestUserAttention(.informationalRequest)
        case .critical:
            post(title: "Mac is too hot", body: "\(reading) Uncover the vents and stop heavy work now.")
            Self.playAlert(.critical, sound: criticalSound)
            NSApp.requestUserAttention(.criticalRequest)
            NSNotification.Name.criticalHeat.post()
        case .normal:
            if old >= .warning { post(title: "Temperature is normal again", body: reading) }
        }
        lastAlert = Date()
    }

    func remindIfNeeded(level: AlertLevel, cpu: Double?, pressure: ThermalPressure) {
        guard level >= .warning, Date().timeIntervalSince(lastAlert) >= Self.reminderInterval else { return }
        levelChanged(from: level, to: level, cpu: cpu, pressure: pressure)
    }

    /// Plays the alert sound and blinks the menu bar item in the color of the level while the sound plays.
    static func playAlert(_ level: AlertLevel, sound: String) {
        let seconds = play(sound)
        NSNotification.Name.alertSound.post(["level": level, "seconds": seconds])
    }

    /// Plays a sound once. Returns its length in seconds.
    @discardableResult
    static func play(_ name: String) -> Double {
        guard name != noSound, let sound = NSSound(named: name) else { return 1 }
        sound.play()
        return sound.duration
    }

    private func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let req = UNNotificationRequest(identifier: "heat", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

extension NSNotification.Name {
    static let criticalHeat = NSNotification.Name("criticalHeat")
    /// Posted when an alert sound starts. userInfo has "level" (AlertLevel) and "seconds" (Double).
    static let alertSound = NSNotification.Name("alertSound")
    func post(_ info: [String: Any]? = nil) { NotificationCenter.default.post(name: self, object: nil, userInfo: info) }
}

func formatPercent(_ p: Double?) -> String {
    guard let p else { return "--" }
    return "\(Int(p.rounded()))%"
}

func formatTemp(_ c: Double?) -> String { TemperatureUnit.current.format(c) }

/// "45 min", "3 h 20 min", and "52 h" from 48 hours.
func formatHours(_ hours: Double) -> String {
    let minutes = Int((hours * 60).rounded())
    if minutes < 60 { return "\(minutes) min" }
    if hours >= 48 { return "\(Int(hours.rounded())) h" }
    return "\(minutes / 60) h \(minutes % 60) min"
}

/// "0.35 W" below 1 W, "4.2 W" below 10 W, "28 W" above.
func formatWatts(_ w: Double) -> String {
    String(format: w < 1 ? "%.2f W" : w < 10 ? "%.1f W" : "%.0f W", w)
}
