import XCTest
@testable import ThermalGuardCore

final class ChartLineTests: XCTestCase {
    let t0 = Date(timeIntervalSinceReferenceDate: 0)

    func readings(_ seconds: [Double], kind: Bool = false) -> [ChartLine.Reading] {
        seconds.map { ChartLine.Reading(date: t0.addingTimeInterval($0), value: 50, kind: kind) }
    }

    func testReadingsEvery2SecondsAreOneLine() {
        let parts = ChartLine.parts(readings([0, 2, 4, 6]), keep: .max)
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts[0].points.count, 4)
    }

    func testSleepEndsTheLine() {
        // The Mac slept for 100 minutes after the reading at 4 s.
        let parts = ChartLine.parts(readings([0, 2, 4, 6004, 6006]), keep: .max)
        XCTAssertEqual(parts.map(\.points.count), [3, 2])
    }

    func testMissingValueEndsTheLine() {
        var r = readings([0, 2])
        r.append(.init(date: t0.addingTimeInterval(4), value: nil))
        r += readings([6, 8])
        XCTAssertEqual(ChartLine.parts(r, keep: .min).map(\.points.count), [2, 2])
    }

    func testKindChangeSharesThePoint() {
        let r = readings([0, 2]) + readings([4, 6], kind: true)
        let parts = ChartLine.parts(r, keep: .min)
        XCTAssertEqual(parts.map(\.kind), [false, true])
        XCTAssertEqual(parts[0].points.last?.date, parts[1].points.first?.date)
    }

    func testSleepDrawsTheGapValue() {
        let parts = ChartLine.parts(readings([0, 2, 6002, 6004]), gapValue: 0, keep: .min)
        XCTAssertEqual(parts.count, 1)
        XCTAssertEqual(parts[0].points.map(\.value), [50, 50, 0, 0, 50, 50])
        XCTAssertEqual(parts[0].points.map { $0.date.timeIntervalSince(t0) }, [0, 2, 4, 6000, 6002, 6004])
    }

    func testGapsAreTheTimesWithoutReadings() {
        let dates = [0.0, 2, 4, 6004, 6006, 9000].map { t0.addingTimeInterval($0) }
        XCTAssertEqual(ChartLine.gaps(dates), [dates[2]...dates[3], dates[4]...dates[5]])
    }

    func testReducedLineKeepsTheGapFlat() {
        // 1000 readings, a sleep of 100 minutes, 1000 readings, reduced to 50 points.
        let before = (0..<1000).map { Double($0) * 2 }
        let after = before.map { $0 + 8000 }
        let parts = ChartLine.parts(readings(before + after), gapValue: 0, buckets: 50, keep: .min)
        XCTAssertEqual(parts.count, 1)
        let zeros = parts[0].points.filter { $0.value == 0 }.map { $0.date.timeIntervalSince(t0) }
        XCTAssertEqual(zeros, [2000, 8000 - 2])
    }
}
