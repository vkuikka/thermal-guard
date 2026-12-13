import XCTest
@testable import ThermalGuardCore

/// The properties of the devices on a USB-C dongle and of a built-in device, from the I/O Registry of an i5-1038NG7.
final class UsbDevicesTests: XCTestCase {
    func testDongleDevices() throws {
        let caseProps: [String: Any] = ["kUSBProductString": "MagSafe Charging Case", "USBPortType": 0, "bDeviceClass": 239,
                                        "UsbPowerSinkAllocation": 500, "UsbPowerSinkCapability": 1000]
        let c = try XCTUnwrap(UsbDevices.device(caseProps, id: 1))
        XCTAssertEqual(c.name, "MagSafe Charging Case")
        XCTAssertEqual(c.allocatedWatts, 2.5)
        XCTAssertFalse(c.partOfHub)

        let lan = try XCTUnwrap(UsbDevices.device(["kUSBProductString": "USB 10/100/1000 LAN", "USB Product Name": "USB 10_100_1000 LAN",
                                                   "USBPortType": 1, "bDeviceClass": 0, "UsbPowerSinkAllocation": 288], id: 2))
        XCTAssertEqual(lan.name, "USB 10/100/1000 LAN")
        XCTAssertEqual(try XCTUnwrap(lan.allocatedWatts), 1.44, accuracy: 0.001)
        XCTAssertTrue(lan.partOfHub)

        let stick = try XCTUnwrap(UsbDevices.device(["USB Product Name": "USB Storage", "USBPortType": 0, "bDeviceClass": 0], id: 3))
        XCTAssertNil(stick.allocatedWatts)
    }

    func testHubsAndBuiltInDevicesAreLeftOut() {
        XCTAssertNil(UsbDevices.device(["kUSBProductString": "USB2.0 Hub", "USBPortType": 5, "bDeviceClass": 9], id: 1))
        XCTAssertNil(UsbDevices.device(["kUSBProductString": "USB2.0 HUB", "USBPortType": 1, "bDeviceClass": 9], id: 2))
        XCTAssertNil(UsbDevices.device(["kUSBProductString": "FaceTime HD Camera (Built-in)", "USBPortType": 2,
                                        "bDeviceClass": 239, "UsbPowerSinkAllocation": 500], id: 3))
    }

    /// The devices of this Mac. Built-in devices are never in the list.
    func testReadLeavesOutBuiltIn() {
        XCTAssertFalse(UsbDevices.read().contains { $0.name.contains("Built-in") || $0.name == "Apple T2 Controller" })
    }
}
