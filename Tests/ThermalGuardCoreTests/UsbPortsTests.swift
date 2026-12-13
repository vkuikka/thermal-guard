import XCTest
@testable import ThermalGuardCore

final class UsbPortsTests: XCTestCase {
    func testLineRoundTrip() {
        let p = UsbPort(number: 4, connected: true, powerConnected: true, macGivesPower: false, macIsHost: false,
                        hasContract: true)
        XCTAssertEqual(p.line, "port 4 connected=1 power=1 gives=0 host=0 contract=1")
        XCTAssertEqual(UsbPorts.parse(p.line), [p])
    }

    func testParseSkipsOtherLines() {
        let out = """
        port 1 connected=0 power=0 gives=0 host=0 contract=0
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
