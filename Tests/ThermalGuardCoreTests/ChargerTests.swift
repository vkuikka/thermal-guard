import XCTest
@testable import ThermalGuardCore

final class ChargerTests: XCTestCase {
    /// The power bank on an i5-1038NG7, as `IOPSCopyExternalPowerAdapterDetails` gave it.
    func testPowerBankDetails() throws {
        let c = try XCTUnwrap(ChargerMeter.reading(["AdapterID": 0, "AdapterVoltage": 12000, "Current": 1670,
                                                    "Description": "pd charger", "IsWireless": 0, "Watts": 20],
                                                   inWatts: 19.7))
        XCTAssertEqual(c.ratedWatts, 20)
        XCTAssertEqual(try XCTUnwrap(c.volts), 12, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(c.amps), 1.67, accuracy: 0.001)
        XCTAssertEqual(c.inWatts, 19.7)
    }

    func testMissingVoltageAndCurrent() throws {
        let c = try XCTUnwrap(ChargerMeter.reading(["Watts": 96], inWatts: nil))
        XCTAssertNil(c.volts)
        XCTAssertNil(c.amps)
    }

    func testNoWattsIsNoCharger() {
        XCTAssertNil(ChargerMeter.reading([:], inWatts: 5))
        XCTAssertNil(ChargerMeter.reading(["Watts": 0], inWatts: 5))
    }

    /// On the power bank the Mac used 46 W while 19.7 W came in, and the battery said that it gave 26.2 W ("PPBR").
    func testBatteryGives() {
        let c = ChargerReading(ratedWatts: 20, volts: 12, amps: 1.67, inWatts: 19.7, batteryOutWatts: 26.2)
        XCTAssertEqual(c.batteryFlow(total: 46, charging: false), .giving(26.2))
        // Without "PPBR" the app takes the difference.
        let noKey = ChargerReading(ratedWatts: 20, volts: 12, amps: 1.67, inWatts: 19.7)
        guard case .giving(let w) = noKey.batteryFlow(total: 46, charging: false) else { return XCTFail() }
        XCTAssertEqual(w, 26.3, accuracy: 0.001)
    }

    /// A 94 W charger with the battery held at 80%: "PPBR" 0.7 W and a total above the power in for a moment.
    func testBatteryHeld() {
        let c = ChargerReading(ratedWatts: 94, volts: 20, amps: 4.7, inWatts: 23, batteryOutWatts: 0.7)
        XCTAssertEqual(c.batteryFlow(total: 26.7, charging: false), .idle)
    }

    func testBatteryCharges() throws {
        let c = ChargerReading(ratedWatts: 20, volts: 12, amps: 1.67, inWatts: 19.7, batteryOutWatts: 0)
        guard case .charging(let w) = c.batteryFlow(total: 8, charging: true) else { return XCTFail() }
        XCTAssertEqual(w, 11.7, accuracy: 0.001)
        XCTAssertEqual(c.batteryFlow(total: 8, charging: false), .idle)
    }
}
