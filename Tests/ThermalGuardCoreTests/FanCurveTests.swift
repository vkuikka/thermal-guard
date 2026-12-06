import XCTest
@testable import ThermalGuardCore

final class FanCurveTests: XCTestCase {
    let curve = FanCurve(points: [.init(celsius: 50, percent: 0), .init(celsius: 70, percent: 40),
                                  .init(celsius: 90, percent: 100)],
                         rampUpSeconds: 10, rampDownSeconds: 20)

    func testPercentIsFlatOutsideThePoints() {
        XCTAssertEqual(curve.percent(at: 30), 0)
        XCTAssertEqual(curve.percent(at: 99), 100)
    }

    func testPercentIsAStraightLineBetweenPoints() {
        XCTAssertEqual(curve.percent(at: 60), 20)
        XCTAssertEqual(curve.percent(at: 80), 70)
        XCTAssertEqual(curve.percent(at: 70), 40)
    }

    func testRampLimitsTheChange() {
        // The ramp up time is 10 s for 100%. In 2 s the speed can change by 20%.
        XCTAssertEqual(curve.ramp(from: 0, to: 100, seconds: 2), 20)
        // The ramp down time is 20 s. In 2 s the speed can change by 10%.
        XCTAssertEqual(curve.ramp(from: 100, to: 0, seconds: 2), 90)
        // It does not go past the target.
        XCTAssertEqual(curve.ramp(from: 50, to: 55, seconds: 2), 55)
        XCTAssertEqual(curve.ramp(from: 50, to: 45, seconds: 2), 45)
    }

    func testZeroRampChangesAtOnce() {
        var c = curve
        c.rampUpSeconds = 0
        XCTAssertEqual(c.ramp(from: 0, to: 100, seconds: 2), 100)
    }

    func testMoveKeepsPointsInOrderAndInRange() {
        var c = curve
        c.move(1, celsius: 95, percent: 150)
        XCTAssertEqual(c.points[1], .init(celsius: 89, percent: 100))
        c.move(0, celsius: 10, percent: -5)
        XCTAssertEqual(c.points[0], .init(celsius: FanCurve.celsiusRange.lowerBound, percent: 0))
    }

    func testRPMUsesTheFanRange() {
        let fan = Fan(index: 0, rpm: 3800, targetRPM: 0, minRPM: 1200, maxRPM: 6400, isManual: false)
        XCTAssertEqual(fan.rpm(percent: 0), 1200)
        XCTAssertEqual(fan.rpm(percent: 100), 6400)
        XCTAssertEqual(fan.rpm(percent: 50), 3800)
        XCTAssertEqual(fan.rangePercent, 50)
    }
}
