import Foundation
import IOKit.ps

/// Tells when a charger connects or disconnects. macOS sends a message on each change of the power sources, also for
/// a drop of a few seconds. The app reads the power only every 2 to 10 s, so it would miss such drops: a power bank
/// on an i5-1038NG7 dropped out for 3 s.
@MainActor
final class ChargerWatcher {
    /// Called with true when a charger connects and with false when it disconnects. Not called for other changes,
    /// such as a new battery percent.
    var onChange: (Bool) -> Void = { _ in }
    private(set) var isConnected = ChargerWatcher.connected()

    func start() {
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ refcon in
            guard let refcon else { return }
            MainActor.assumeIsolated { Unmanaged<ChargerWatcher>.fromOpaque(refcon).takeUnretainedValue().check() }
        }, me)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    private func check() {
        let now = Self.connected()
        guard now != isConnected else { return }
        isConnected = now
        onChange(now)
    }

    private nonisolated static func connected() -> Bool {
        IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() != nil
    }
}
