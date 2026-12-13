import XCTest
@testable import ThermalGuardCore

final class ChargeHoldTests: XCTestCase {
    /// The "policies" of /Library/Preferences/com.apple.powerd.charging.plist on a 2020 Intel MacBook Pro, while
    /// Optimized Battery Charging held the battery at 80 percent.
    static let policies = Data(base64Encoded: "YnBsaXN0MDDUAQIDBAUGBwpYJHZlcnNpb25ZJGFyY2hpdmVyVCR0b3BYJG9iamVjdHMSAAGGoF8QD05TS2V5ZWRBcmNoaXZlctEICVRyb290gAGoCwwSJCUpLzNVJG51bGzSDQ4PEVpOUy5vYmplY3RzViRjbGFzc6EQgAKAB9kTFBUOFhcYGRobHB0eHyAgICNWcmVhc29uVW93bmVyWHNvY2xpbWl0VWRyYWluWnRlcm1pbmF0ZWRebm9DaGFyZ2VUb0Z1bGxdaXNFbmRPZkNoYXJnZVV0b2tlboADEQFJEFCABgkICAiABF8QGG9wdGltaXplZEJhdHRlcnlDaGFyZ2luZ9ImDicoXE5TLnV1aWRieXRlc08QELnKWfoRJkvyiDHkmJ5yh9qABdIqKywtWiRjbGFzc25hbWVYJGNsYXNzZXNWTlNVVUlEoiwuWE5TT2JqZWN00iorMDFfEBBDaGFyZ2VDdHJsUG9saWN5ojIuXxAQQ2hhcmdlQ3RybFBvbGljedIqKzQ1Xk5TTXV0YWJsZUFycmF5ozQ2LldOU0FycmF5AAgAEQAaACQAKQAyADcASQBMAFEAUwBcAGIAZwByAHkAewB9AH8AkgCZAJ8AqACuALkAyADWANwA3gDhAOMA5QDmAOcA6ADpAOsBBgELARgBKwEtATIBPQFGAU0BUAFZAV4BcQF0AYcBjAGbAZ8AAAAAAAACAQAAAAAAAAA3AAAAAAAAAAAAAAAAAAABpw==")!

    func file(_ policies: Data) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["bootSessionUUID": "x", "policies": policies],
                                           format: .binary, options: 0)
    }

    func testOptimizedCharging() throws {
        let hold = try XCTUnwrap(ChargeHold.parse(file(Self.policies)))
        XCTAssertEqual(hold, ChargeHold(reason: "optimizedBatteryCharging", limitPercent: 80))
        XCTAssertEqual(hold.reasonText, "Optimized battery charging")
    }

    func testNoPolicies() throws {
        let empty = try NSKeyedArchiver.archivedData(withRootObject: NSMutableArray(), requiringSecureCoding: false)
        XCTAssertNil(ChargeHold.parse(try file(empty)))
        XCTAssertNil(ChargeHold.parse(Data("x".utf8)))
    }

    func testChargerName() {
        let d: [String: Any] = ["Watts": 94, "AdapterVoltage": 20000, "Current": 4700, "Name": "96W USB-C Power Adapter"]
        XCTAssertEqual(ChargerMeter.reading(d, inWatts: nil)?.name, "96W USB-C Power Adapter")
        XCTAssertNil(ChargerMeter.reading(["Watts": 20], inWatts: nil)?.name)
    }

    func testChargeLimitSteps() {
        XCTAssertEqual(ChargeLimit.atFraction(0.9), 90)
        XCTAssertEqual(ChargeLimit.atFraction(0.67), 67)
        XCTAssertEqual(ChargeLimit.atFraction(0.874), 87)
        XCTAssertEqual(ChargeLimit.atFraction(0.2), 50)
        XCTAssertEqual(ChargeLimit.atFraction(1.3), 100)
        XCTAssertEqual(ChargeLimit.clamp(20), 50)
    }
}
