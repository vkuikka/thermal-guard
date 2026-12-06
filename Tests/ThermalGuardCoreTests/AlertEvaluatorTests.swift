import XCTest
@testable import ThermalGuardCore

final class AlertEvaluatorTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 0)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    func testShortSpikeDoesNotWarn() {
        var e = AlertEvaluator()
        e.update(cpu: 95, pressure: .nominal, now: at(0))
        e.update(cpu: 95, pressure: .nominal, now: at(3))
        XCTAssertEqual(e.update(cpu: 70, pressure: .nominal, now: at(5)), .normal)
    }

    func testSustainedHeatWarns() {
        var e = AlertEvaluator()
        e.update(cpu: 92, pressure: .nominal, now: at(0))
        XCTAssertEqual(e.update(cpu: 92, pressure: .nominal, now: at(4)), .normal)
        XCTAssertEqual(e.update(cpu: 92, pressure: .nominal, now: at(5)), .warning)
    }

    func testCritical() {
        var e = AlertEvaluator()
        e.update(cpu: 99, pressure: .nominal, now: at(0))
        XCTAssertEqual(e.update(cpu: 99, pressure: .nominal, now: at(5)), .critical)
    }

    func testHysteresisKeepsAlertUntilCooler() {
        var e = AlertEvaluator()
        e.update(cpu: 92, pressure: .nominal, now: at(0))
        e.update(cpu: 92, pressure: .nominal, now: at(20))
        XCTAssertEqual(e.update(cpu: 87, pressure: .nominal, now: at(22)), .warning)
        XCTAssertEqual(e.update(cpu: 84, pressure: .nominal, now: at(24)), .normal)
    }

    func testPressureWarnsImmediately() {
        var e = AlertEvaluator()
        XCTAssertEqual(e.update(cpu: 60, pressure: .moderate, now: at(0)), .normal)
        XCTAssertEqual(e.update(cpu: 60, pressure: .heavy, now: at(1)), .warning)
        XCTAssertEqual(e.update(cpu: 60, pressure: .trapping, now: at(2)), .critical)
        XCTAssertEqual(e.update(cpu: 60, pressure: .nominal, now: at(3)), .normal)
    }

    func testMissingCPUReadingUsesPressureOnly() {
        var e = AlertEvaluator()
        XCTAssertEqual(e.update(cpu: nil, pressure: .heavy, now: at(0)), .warning)
    }
}

final class FanSideTests: XCTestCase {
    func testSide() {
        XCTAssertEqual(Fan.side(index: 0, count: 2), .left)
        XCTAssertEqual(Fan.side(index: 1, count: 2), .right)
        XCTAssertEqual(Fan.side(index: 0, count: 1), .center)
        XCTAssertEqual(Fan.side(index: 1, count: 3), .center)
        XCTAssertEqual(Fan.name(index: 0, count: 2), "Left fan")
        XCTAssertEqual(Fan.name(index: 1, count: 2), "Right fan")
        XCTAssertEqual(Fan.name(index: 0, count: 1), "Fan 1")
    }
}

final class CPUSpeedTests: XCTestCase {
    func testMeasuresSpeed() throws {
        guard CPUSpeed.canMeasure else {
            XCTAssertNil(CPUSpeed.measureGHz())  // Apple silicon
            return
        }
        XCTAssertEqual(CPUSpeed.maxGHz, 3.8)  // i5-1038NG7 in the Intel Mac
        let ghz = try XCTUnwrap(CPUSpeed.measureGHz())
        XCTAssertGreaterThan(ghz, 0.4)
        XCTAssertLessThan(ghz, 4.0)
        XCTAssertNotNil(CPUSpeed.macOSLimit())
    }
}

final class SpeedReferenceTests: XCTestCase {
    func testLearnsTopSpeedFromCoolReadings() {
        var r = SpeedReference()
        XCTAssertNil(r.ghz)
        for _ in 0..<3 { r.add(ghz: 3.29, cpuCelsius: 50) }
        r.add(ghz: 2.4, cpuCelsius: 50)
        XCTAssertEqual(r.ghz, 3.3)
    }

    func testIgnoresHotReadingsAndSingleSpikes() {
        var r = SpeedReference()
        for _ in 0..<3 { r.add(ghz: 3.29, cpuCelsius: 50) }
        for _ in 0..<5 { r.add(ghz: 3.6, cpuCelsius: 80) }  // hot: not counted
        r.add(ghz: 3.8, cpuCelsius: 50)                      // one spike: not enough
        XCTAssertEqual(r.ghz, 3.3)
        r.add(ghz: 3.8, cpuCelsius: 50)
        r.add(ghz: 3.8, cpuCelsius: 50)
        XCTAssertEqual(r.ghz, 3.8)
    }
}

final class ProcessListTests: XCTestCase {
    func testGroupsHelpersUnderTheirApp() {
        let ps = """
         40.0   101 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome
         24.0   102 /Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)
         56.0   103 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
          8.0   104 .venv/bin/python
          0.0   105 /usr/sbin/idle
        """
        let apps = ProcessList.parse(ps, cpuCount: 8, limit: 8) { $0 == 104 ? "uvicorn (plottery_app)" : nil }
        XCTAssertEqual(apps.map(\.name), ["Google Chrome", "WindowServer (screen drawing)", "python: uvicorn (plottery_app)"])
        XCTAssertEqual(apps[0].percent, 8, accuracy: 0.001)       // (40 + 24) / 8 cores
        XCTAssertEqual(apps[0].appPath, "/Applications/Google Chrome.app")
        XCTAssertNil(apps[1].appPath)
    }

    func testScriptName() {
        XCTAssertEqual(ProcessList.scriptName(args: ["python", "-m", "uvicorn", "game.app:app"]), "uvicorn")
        XCTAssertEqual(ProcessList.scriptName(args: ["node", "--inspect", "/x/server.js"]), "server.js")
        XCTAssertNil(ProcessList.scriptName(args: ["python"]))
    }

    func testDescribesOwnProcess() {
        // This test process is not an interpreter, but its arguments can still be read.
        XCTAssertNotNil(ProcessList.scriptDescription(pid: getpid()))
    }

    func testSampleReadsProcesses() {
        XCTAssertFalse(ProcessList.sample().isEmpty)
    }
}

final class TemperatureUnitTests: XCTestCase {
    func testFormat() {
        XCTAssertEqual(TemperatureUnit.celsius.format(90), "90°C")
        XCTAssertEqual(TemperatureUnit.fahrenheit.format(90), "194°F")
        XCTAssertEqual(TemperatureUnit.fahrenheit.format(nil), "--")
        XCTAssertEqual(TemperatureUnit.fahrenheit.convert(100), 212, accuracy: 0.001)
    }
}

final class DownsampleTests: XCTestCase {
    func testKeepsPeaksAndDrops() {
        let t0 = Date(timeIntervalSince1970: 0)
        let values: [Double] = [50, 51, 99, 50, 50, 50, 20, 50, 50]
        let points = values.enumerated().map { (date: t0.addingTimeInterval(Double($0.offset)), value: $0.element) }
        XCTAssertEqual(Downsample.series(points, buckets: 3, keep: .max).map(\.value), [99, 50, 50])
        XCTAssertEqual(Downsample.series(points, buckets: 3, keep: .min).map(\.value), [50, 50, 20])
        XCTAssertEqual(Downsample.series(points, buckets: 20, keep: .max).count, 9)  // short series unchanged
    }
}

final class SMCTests: XCTestCase {
    func testReadsSensorsOnThisMac() {
        let s = SMCReader.snapshot()
        XCTAssertNotNil(s.cpuCelsius)
        XCTAssertFalse(s.fans.isEmpty)
        if SMCReader.isAppleSilicon {
            XCTAssertEqual(s.sensors.filter { ["CPU", "GPU"].contains($0.key) }.count, 2)
        }
    }

    /// Readings of the core keys of an M2 Pro. Cores that are off give 0 and values below 10.
    func testHottestSkipsValuesThatAreNotTemperatures() {
        XCTAssertEqual(SMCReader.hottest([0, 6.7, 8.425, 4.633, 38.8, 40.76]), 40.76)
        XCTAssertNil(SMCReader.hottest([0, 6.7, 8.425]))
        XCTAssertEqual(SMCReader.hottest([52, 130, 200]), 52)
    }

    func testFloatEncodingRoundTrip() {
        let bytes = SMCReader.encode(3000, forKey: "F0Tg")
        XCTAssertEqual(bytes?.count, 4)
        let f = bytes!.withUnsafeBytes { $0.load(as: Float.self) }
        XCTAssertEqual(f, 3000)
    }
}
