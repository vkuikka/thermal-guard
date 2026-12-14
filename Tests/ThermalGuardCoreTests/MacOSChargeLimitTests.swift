import XCTest
@testable import ThermalGuardCore

final class MacOSChargeLimitTests: XCTestCase {
    func testChoicesOfAppleSilicon() {
        let choices = [80, 85, 90, 95, 100]
        XCTAssertEqual(ChargeLimit.atFraction(0.5, choices: choices), 80)
        XCTAssertEqual(ChargeLimit.atFraction(0.86, choices: choices), 85)
        XCTAssertEqual(ChargeLimit.atFraction(0.88, choices: choices), 90)
        XCTAssertEqual(ChargeLimit.atFraction(0.99, choices: choices), 100)
        XCTAssertEqual(ChargeLimit.atFraction(1.3, choices: choices), 100)
    }

    /// Reads the limit of this Mac. It does not change it. On Intel there is none.
    func testReadsTheLimitOfThisMac() throws {
        guard SMCReader.isAppleSilicon else {
            XCTAssertNil(MacOSChargeLimit.read())
            return
        }
        let start = Date()
        guard let state = MacOSChargeLimit.read() else { throw XCTSkip("macOS older than 26.4") }
        let ms = Date().timeIntervalSince(start) * 1000
        print("macOS charge limit: \(state.limit)%, choices \(state.choices), first read \(Int(ms)) ms")
        let t = Date()
        for _ in 0..<20 { _ = MacOSChargeLimit.read() }
        print("one more read: \(Date().timeIntervalSince(t) / 20 * 1000) ms")
        XCTAssertTrue(state.choices.contains(100))
        XCTAssertTrue(state.choices.contains(state.limit))
    }

    /// Sets the limit of this Mac to 90% and back. It changes a setting of macOS, so it runs only with
    /// TG_WRITE_CHARGE_LIMIT=1.
    func testSetsTheLimitOfThisMac() throws {
        guard ProcessInfo.processInfo.environment["TG_WRITE_CHARGE_LIMIT"] == "1" else {
            throw XCTSkip("set TG_WRITE_CHARGE_LIMIT=1 to change the charge limit of this Mac")
        }
        let before = try XCTUnwrap(MacOSChargeLimit.read())
        defer { XCTAssertNil(MacOSChargeLimit.set(before.limit)); XCTAssertEqual(MacOSChargeLimit.read()?.limit, before.limit) }
        for want in [90, 85, 100] {
            XCTAssertNil(MacOSChargeLimit.set(want))
            XCTAssertEqual(MacOSChargeLimit.read()?.limit, want)
            print("set \(want)%: macOS has \(MacOSChargeLimit.read()?.limit ?? -1)%")
        }
    }
}
