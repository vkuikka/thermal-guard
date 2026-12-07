import Foundation
import IOKit

/// Tells when the lid closes and opens. macOS turns the display off at once when the lid closes, but sleep starts
/// later, on an i5-1038NG7 about 15 s later.
@MainActor
final class LidWatcher {
    /// `kIOPMMessageClamshellStateChange` in IOKit/pwr_mgt/IOPM.h. Swift does not import it.
    private nonisolated static let lidMessage: UInt32 = 0xE003_4100
    /// Bits of the message argument: the lid is closed, and a closed lid puts the Mac to sleep.
    private nonisolated static let closedBit = 1, sleepBit = 2

    /// Called with true when the lid closes and the Mac will sleep, and with false when the lid opens.
    var onChange: (Bool) -> Void = { _ in }
    /// For testing: the lid state that `isClosed` gives, in place of the real one.
    var simulatedClosed: Bool?
    private var port: IONotificationPortRef?
    private var notifier: io_object_t = 0
    private var root: io_service_t = 0

    func start() {
        root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddInterestNotification(port, root, kIOGeneralInterest, { refcon, _, type, argument in
            guard type == LidWatcher.lidMessage, let refcon else { return }
            let bits = Int(bitPattern: argument)
            let closed = bits & LidWatcher.closedBit != 0 && bits & LidWatcher.sleepBit != 0
            MainActor.assumeIsolated { Unmanaged<LidWatcher>.fromOpaque(refcon).takeUnretainedValue().onChange(closed) }
        }, me, &notifier)
    }

    /// Reads the lid from the registry. False on a Mac without a lid, and with an external display in use.
    var isClosed: Bool {
        if let simulatedClosed { return simulatedClosed }
        func flag(_ key: String) -> Bool {
            IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool ?? false
        }
        return root != 0 && flag("AppleClamshellState") && flag("AppleClamshellCausesSleep")
    }
}
