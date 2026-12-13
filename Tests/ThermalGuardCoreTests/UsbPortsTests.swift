import XCTest
@testable import ThermalGuardCore

final class UsbPortsTests: XCTestCase {
    /// The power options of a 20 W power bank on an i5-1038NG7, from register 0x30 of the port chip.
    static let powerBank: [UInt32] = [0x0801_90F0, 0x0002_D0DE, 0x0003_C0A7, 0xC0DC_2128]

    func testPowerBankOptions() {
        let texts = Self.powerBank.map { PowerOption(raw: $0).text }
        XCTAssertEqual(texts, ["5 V 2.4 A", "9 V 2.22 A", "12 V 1.67 A", "3.3 to 11 V 2 A"])
        XCTAssertFalse(PowerOption(raw: Self.powerBank[0]).dualRole)
    }

    /// The power options that an iPhone takes, from register 0x31 while the Mac gave it power.
    func testIPhoneTakes() {
        let options = [0x0C01_90FF, 0x53B1_7C72, 0x93B1_7CFF].map { PowerOption(raw: $0) }
        XCTAssertEqual(options.map(\.text), ["5 V 2.55 A", "4.75 to 15.75 V 28.5 W", "4.75 to 15.75 V 2.55 A"])
        let p = UsbPort(number: 1, connected: true, powerConnected: true, macGivesPower: true, macIsHost: true,
                        hasContract: true, takes: options)
        XCTAssertEqual(p.canSwap, false)
        XCTAssertEqual(UsbPorts.parse(p.line), [p])
    }

    func testCanSwap() {
        func port(gives: Bool, first: UInt32?) -> UsbPort {
            UsbPort(number: 1, connected: true, powerConnected: true, macGivesPower: gives, macIsHost: false,
                    hasContract: true, offers: first.map { [PowerOption(raw: $0)] } ?? [])
        }
        XCTAssertEqual(port(gives: false, first: Self.powerBank[0]).canSwap, false)
        // The same option with bit 29 set: a device that can swap.
        XCTAssertEqual(port(gives: false, first: Self.powerBank[0] | 1 << 29).canSwap, true)
        XCTAssertNil(port(gives: false, first: nil).canSwap)
        XCTAssertNil(port(gives: true, first: nil).canSwap)
    }

    /// The power bank's contract from register 0x35: 12 V at 1.67 A, as `pmset -g ac` showed.
    func testContractWatts() throws {
        let p = UsbPort(number: 4, connected: true, powerConnected: true, macGivesPower: false, macIsHost: false,
                        hasContract: true, contractRequest: 0x3782_9CA7, contractOption: 0x0003_C0A7)
        XCTAssertEqual(try XCTUnwrap(p.contractWatts), 20.04, accuracy: 0.01)
        XCTAssertEqual(UsbPorts.parse(p.line), [p])
        let none = UsbPort(number: 1, connected: true, powerConnected: true, macGivesPower: true, macIsHost: true,
                           hasContract: false)
        XCTAssertNil(none.contractWatts)
    }

    /// A 20 W power bank on port 4 and a weaker charger without Power Delivery on port 2. macOS used the power bank.
    func testChargingPort() {
        let bank = UsbPort(number: 4, connected: true, powerConnected: true, macGivesPower: false, macIsHost: false,
                           hasContract: true, contractRequest: 0x3782_9CA7, contractOption: 0x0003_C0A7, typeCCurrent: 3)
        let weak = UsbPort(number: 2, connected: true, powerConnected: true, macGivesPower: false, macIsHost: false,
                           hasContract: false, typeCCurrent: 1)
        XCTAssertEqual(weak.maxWatts, 7.5)
        XCTAssertEqual(UsbPorts.parse(weak.line), [weak])
        XCTAssertEqual(UsbPorts.chargingPort([weak, bank], chargerWatts: 20), 4)
        XCTAssertEqual(UsbPorts.chargingPort([weak, bank], chargerWatts: 7), 2)
        XCTAssertEqual(UsbPorts.chargingPort([weak], chargerWatts: nil), 2)
        XCTAssertNil(UsbPorts.chargingPort([weak, bank], chargerWatts: nil))
        XCTAssertNil(UsbPorts.chargingPort([], chargerWatts: 20))
    }

    func testLineRoundTrip() {
        let p = UsbPort(number: 4, connected: true, powerConnected: true, macGivesPower: false, macIsHost: false,
                        hasContract: true, offers: Self.powerBank.map(PowerOption.init))
        XCTAssertEqual(p.line, "port 4 connected=1 power=1 gives=0 host=0 contract=1 offers=080190F0,0002D0DE,0003C0A7,C0DC2128 takes= request=00000000 option=00000000 current=0")
        XCTAssertEqual(UsbPorts.parse(p.line), [p])
        let empty = UsbPort(number: 1, connected: false, powerConnected: false, macGivesPower: false, macIsHost: false,
                            hasContract: false)
        XCTAssertEqual(UsbPorts.parse(empty.line), [empty])
    }

    func testParseSkipsOtherLines() {
        let out = """
        port 1 connected=0 power=0 gives=0 host=0 contract=0 offers=
        something else
        port 2 connected=1 power=1 gives=1 host=1 contract=0
        port x connected=1 power=1 gives=1 host=1 contract=0
        port 3 connected=1 power=1
        """
        let ports = UsbPorts.parse(out)
        XCTAssertEqual(ports.map(\.number), [1, 2])
        XCTAssertFalse(ports[0].connected)
        XCTAssertTrue(ports[1].macGivesPower)
        XCTAssertFalse(ports[1].hasContract)
    }

    /// As a normal user the app cannot open the port chips.
    func testReadNeedsRoot() throws {
        try XCTSkipIf(getuid() == 0)
        XCTAssertNil(UsbPorts.read())
    }
}

final class UsbCNumbersTests: XCTestCase {
    /// The sockets of an i5-1038NG7: the first controller has sockets 2 and 1, the second 4 and 3.
    func testChipNumbers() {
        XCTAssertEqual(UsbPorts.chipNumbers([[2, 1], [4, 3]]), [1: 2, 2: 1, 3: 4, 4: 3])
        // A controller with an unknown number of sockets is left out.
        XCTAssertEqual(UsbPorts.chipNumbers([[2], [4, 3]]), [3: 4, 4: 3])
    }

    /// On a Mac with port chips, each chip gets a different USB-C port number.
    func testThisMac() {
        let map = UsbPorts.usbCNumbers()
        XCTAssertEqual(Set(map.values).count, map.count)
    }
}
