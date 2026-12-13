import Foundation
import IOKit

/// A USB device that is connected to the Mac, also through a hub. From the I/O Registry, without root.
public struct UsbDevice: Equatable, Sendable, Identifiable {
    public let id: UInt64
    public let name: String
    /// The power that macOS set aside for the device, at 5 V ("Power Allocated" in System Information). The device
    /// can take less. Nil when macOS gives none, for example for a USB stick on a hub with its own power.
    public let allocatedWatts: Double?
    /// The device is part of a hub or dongle, such as its network adapter, and not plugged into it.
    public let partOfHub: Bool
    /// The device is connected through a hub.
    public let behindHub: Bool
    /// The USB-C port of the Mac that the device is on, as macOS numbers it (`UsbCPortNumber`). Nil when macOS does
    /// not give it.
    public let usbCPort: Int?

    public init(id: UInt64, name: String, allocatedWatts: Double?, partOfHub: Bool = false, behindHub: Bool = false,
                usbCPort: Int? = nil) {
        self.id = id
        self.name = name
        self.allocatedWatts = allocatedWatts
        self.partOfHub = partOfHub
        self.behindHub = behindHub
        self.usbCPort = usbCPort
    }
}

public enum UsbDevices {
    /// Lists the USB devices that are not built in and are not hubs.
    public static func read() -> [UsbDevice] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(it) }
        var devices: [UsbDevice] = []
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(s, &id)
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(s, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any],
                  let d = device(dict, id: id) else { continue }
            let up = ancestry(s)
            devices.append(UsbDevice(id: d.id, name: d.name, allocatedWatts: d.allocatedWatts, partOfHub: d.partOfHub,
                                     behindHub: up.behindHub, usbCPort: up.usbCPort))
        }
        return devices
    }

    /// Walks up the I/O Registry from a device to the port of the USB controller. That port has `UsbCPortNumber`. A
    /// hub on the way means that the device is behind a hub.
    static func ancestry(_ device: io_registry_entry_t) -> (usbCPort: Int?, behindHub: Bool) {
        var behindHub = false
        var entry = device
        IOObjectRetain(entry)
        defer { IOObjectRelease(entry) }
        for _ in 0..<16 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { break }
            IOObjectRelease(entry)
            entry = parent
            func int(_ key: String) -> Int? {
                (IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
            }
            if let n = int("UsbCPortNumber") { return (n, behindHub) }
            if int("bDeviceClass") == 9 { behindHub = true }
        }
        return (nil, behindHub)
    }

    /// `USBPortType` 2 is a built-in device, such as the camera or the keyboard of a MacBook Pro with a T2 chip.
    /// 0 is a removable device, 1 a device that is part of a hub or dongle, and 5 a hub on a USB-C port.
    /// `bDeviceClass` 9 is a hub. Returns nil for built-in devices and hubs.
    static func device(_ p: [String: Any], id: UInt64) -> UsbDevice? {
        func int(_ key: String) -> Int? { (p[key] as? NSNumber)?.intValue }
        guard int("USBPortType") != 2, int("bDeviceClass") != 9 else { return nil }
        let name = (p["kUSBProductString"] as? String) ?? (p["USB Product Name"] as? String) ?? "USB device"
        let mA = int("UsbPowerSinkAllocation").flatMap { $0 > 0 ? $0 : nil }
        return UsbDevice(id: id, name: name, allocatedWatts: mA.map { Double($0) * 5 / 1000 }, partOfHub: int("USBPortType") == 1)
    }
}
