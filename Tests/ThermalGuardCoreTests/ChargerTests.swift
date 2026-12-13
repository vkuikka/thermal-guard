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
        XCTAssertNil(c.batteryWatts(total: 10))
    }

    func testNoWattsIsNoCharger() {
        XCTAssertNil(ChargerMeter.reading([:], inWatts: 5))
        XCTAssertNil(ChargerMeter.reading(["Watts": 0], inWatts: 5))
    }

    /// On the power bank the Mac used 46 W while 19.7 W came in, so the battery gave 26.3 W. The SMC said 26.2 W
    /// ("PPBR").
    func testBatteryWatts() throws {
        let c = ChargerReading(ratedWatts: 20, volts: 12, amps: 1.67, inWatts: 19.7)
        XCTAssertEqual(try XCTUnwrap(c.batteryWatts(total: 46.0)), -26.3, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(c.batteryWatts(total: 8.0)), 11.7, accuracy: 0.001)
    }
}
