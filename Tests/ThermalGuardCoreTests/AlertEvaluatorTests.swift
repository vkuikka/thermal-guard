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
        if SMCReader.isAppleSilicon {
            XCTAssertTrue(CPUSpeed.canMeasure)
            let max = try XCTUnwrap(CPUSpeed.maxGHz)
            XCTAssertGreaterThan(max, 2)
            XCTAssertLessThan(max, 6)
            if SMCReader.chipName == "Apple M2 Pro" {
                XCTAssertEqual(max, 3.504, accuracy: 0.0001)
                XCTAssertEqual(SpeedSteps.efficiencyGHz, [0.912, 1.284, 1.752, 2.004, 2.256, 2.424])
                XCTAssertEqual(CPUSpeed.efficiencyMaxGHz ?? 0, 2.424, accuracy: 0.0001)
            }
            _ = CPUSpeed.measureGHz()
            // Keeps a few threads busy, so a performance core runs.
            DispatchQueue.concurrentPerform(iterations: 4) { _ in
                let end = Date().addingTimeInterval(0.3)
                var x = 0
                while Date() < end { x &+= 1 }
                XCTAssertNotEqual(x, 0)
            }
            let r = try XCTUnwrap(CPUSpeed.measure())
            let ghz = try XCTUnwrap(r.ghz)
            XCTAssertTrue(SpeedSteps.ghz?.contains(ghz) ?? false)
            if let e = r.efficiencyGHz { XCTAssertTrue(SpeedSteps.efficiencyGHz?.contains(e) ?? false) }
            XCTAssertGreaterThan(r.busySeconds, 0)
            return
        }
        XCTAssertEqual(CPUSpeed.maxGHz, 3.8)  // i5-1038NG7 in the Intel Mac
        let ghz = try XCTUnwrap(CPUSpeed.measureGHz())
        XCTAssertGreaterThan(ghz, 0.4)
        XCTAssertLessThan(ghz, 4.0)
        XCTAssertNotNil(CPUSpeed.macOSLimit())
    }
}

final class SpeedShownTests: XCTestCase {
    private let now = Date()

    private func reading(_ age: TimeInterval, _ ghz: Double?, _ eGHz: Double? = nil, busy: Double = 0, eBusy: Double = 0) -> SpeedReading {
        SpeedReading(date: now.addingTimeInterval(-age), ghz: ghz, efficiencyGHz: eGHz, busySeconds: busy, efficiencyBusySeconds: eBusy)
    }

    private func shown(_ r: [SpeedReading], max: Double? = 3.5, eMax: Double? = 2.4) -> (percent: Double?, efficiency: Bool) {
        CPUSpeed.shown(r, now: now, maxGHz: max, efficiencyMaxGHz: eMax)
    }

    /// Intel readings have no efficiency cores and no busy time.
    func testHighestReadingOfTheLast30Seconds() {
        let r = shown([reading(40, 3.5), reading(20, 2.7), reading(0, 1.4)], eMax: nil)
        XCTAssertEqual(r.percent ?? 0, 2.7 / 3.5 * 100, accuracy: 0.001)
        XCTAssertFalse(r.efficiency)
        XCTAssertEqual(shown([reading(0, 3.9)]).percent, 100)
    }

    /// As on an M2 Pro at light work: the efficiency cores are busy 140%, the performance cores 15%.
    func testShowsTheKindOfCoresThatWorkedLonger() {
        let light = shown([reading(2, 3.5, 2.4, busy: 0.3, eBusy: 2.8), reading(0, 2.0, 1.2, busy: 0.3, eBusy: 2.8)])
        XCTAssertEqual(light.percent, 100)
        XCTAssertTrue(light.efficiency)
        let heavy = shown([reading(0, 2.8, 2.4, busy: 16, eBusy: 8)])
        XCTAssertEqual(heavy.percent ?? 0, 80, accuracy: 0.001)
        XCTAssertFalse(heavy.efficiency)
    }

    /// When the performance cores did not run, the efficiency cores are shown even without busy time.
    func testEfficiencyCoresWhenTheFastestDidNotRun() {
        let r = shown([reading(0, nil, 1.2)])
        XCTAssertEqual(r.percent ?? 0, 50, accuracy: 0.001)
        XCTAssertTrue(r.efficiency)
    }

    /// An old reading does not count. Without a top speed there is no percent.
    func testNoSpeedWithoutARecentReading() {
        XCTAssertNil(shown([]).percent)
        XCTAssertNil(shown([reading(31, 3.5, 2.4, eBusy: 1)]).percent)
        XCTAssertNil(shown([reading(0, 3.5)], max: nil).percent)
        XCTAssertNil(shown([reading(0, nil, 2.4)], eMax: nil).percent)
    }
}

final class BatteryTests: XCTestCase {
    /// The properties of this M2 Pro on battery.
    func testReadsAnAppleSiliconBattery() throws {
        let b = try XCTUnwrap(BatteryMeter.reading([
            "CurrentCapacity": 70, "MaxCapacity": 100, "AppleRawCurrentCapacity": 5053, "Voltage": 11878,
            "ExternalConnected": false, "IsCharging": false, "Amperage": -290, "AvgTimeToEmpty": 852,
        ]))
        XCTAssertEqual(b.percent, 70)
        XCTAssertEqual(b.wattHours, 60.02, accuracy: 0.01)
        XCTAssertTrue(b.onBattery)
        XCTAssertEqual(b.macOSMinutesLeft, 852)
        XCTAssertEqual(b.hours(at: 4) ?? 0, 15.0, accuracy: 0.01)
        XCTAssertNil(b.hours(at: 0))
    }

    /// Older Intel Macs give the charge in mAh in "CurrentCapacity". On the power adapter there is no estimate.
    func testReadsAnOlderIntelBattery() throws {
        let b = try XCTUnwrap(BatteryMeter.reading([
            "CurrentCapacity": 4000, "MaxCapacity": 5000, "Voltage": 12000, "ExternalConnected": true,
            "IsCharging": true, "Amperage": 1500, "AvgTimeToEmpty": 65535,
        ]))
        XCTAssertEqual(b.percent, 80)
        XCTAssertEqual(b.wattHours, 48, accuracy: 0.001)
        XCTAssertFalse(b.onBattery)
        XCTAssertTrue(b.charging)
        XCTAssertNil(b.macOSMinutesLeft)
    }

    /// The app shows the percent that macOS shows, not the one from the battery's own chip.
    func testUsesThePercentThatMacOSShows() throws {
        let b = try XCTUnwrap(BatteryMeter.reading([
            "CurrentCapacity": 3743, "MaxCapacity": 3980, "Voltage": 11846,
        ], shown: (99, nil)))
        XCTAssertEqual(b.percent, 99)
        XCTAssertEqual(b.chipPercent, 94)
        XCTAssertEqual(b.wattHours, 44.34, accuracy: 0.01)
    }

    /// The chip's percent is "StateOfCharge" when there is one. This Intel MacBook Pro with a charge limit of 80%:
    /// macOS showed 95% and the SMC held the battery at the chip's 91%.
    func testChipPercentIsTheStateOfCharge() throws {
        let b = try XCTUnwrap(BatteryMeter.reading([
            "CurrentCapacity": 3658, "MaxCapacity": 4049, "AppleRawCurrentCapacity": 3658, "AppleRawMaxCapacity": 4049,
            "Voltage": 12365, "BatteryData": ["StateOfCharge": 91, "UISoc": 95],
        ], shown: (95, nil)))
        XCTAssertEqual(b.percent, 95)
        XCTAssertEqual(b.chipPercent, 91)
        XCTAssertEqual(try XCTUnwrap(b.macOSScale), 95.0 / 90.343, accuracy: 0.001)
    }

    /// No scale while macOS shows 100%: the chip's percent can then be anything from about 95% up.
    func testNoScaleWhenFull() throws {
        let b = try XCTUnwrap(BatteryMeter.reading([
            "CurrentCapacity": 3900, "MaxCapacity": 4049, "Voltage": 12500,
        ], shown: (100, nil)))
        XCTAssertNil(b.macOSScale)
    }

    /// A limit of 80% as macOS shows it is 76% for the SMC on this Mac, and back.
    func testChargeLimitInTheChipsPercent() {
        let scale = 95.0 / 90.343
        XCTAssertEqual(ChargeLimit.smcValue(forShown: 80, scale: scale), 76)
        XCTAssertEqual(ChargeLimit.shown(smcValue: 76, scale: scale), 80)
        XCTAssertEqual(ChargeLimit.smcValue(forShown: 100, scale: scale), 100)
        XCTAssertEqual(ChargeLimit.shown(smcValue: 100, scale: scale), 100)
        XCTAssertEqual(ChargeLimit.smcValue(forShown: 80, scale: 1), 80)
    }

    /// The time left is macOS's estimate, not the battery chip's average of about one minute. While macOS has no
    /// estimate yet, the app shows none.
    func testUsesTheTimeLeftThatMacOSShows() throws {
        let props: [String: Any] = [
            "CurrentCapacity": 100, "MaxCapacity": 100, "AppleRawCurrentCapacity": 7790, "Voltage": 12960,
            "ExternalConnected": false, "AvgTimeToEmpty": 624,
        ]
        XCTAssertEqual(try XCTUnwrap(BatteryMeter.reading(props, shown: (100, 1104))).macOSMinutesLeft, 1104)
        XCTAssertNil(try XCTUnwrap(BatteryMeter.reading(props, shown: (100, nil))).macOSMinutesLeft)
        XCTAssertEqual(try XCTUnwrap(BatteryMeter.reading(props)).macOSMinutesLeft, 624)
        var adapter = props
        adapter["ExternalConnected"] = true
        XCTAssertNil(try XCTUnwrap(BatteryMeter.reading(adapter, shown: (100, 1104))).macOSMinutesLeft)
    }

    func testNoBatteryWithoutTheValues() {
        XCTAssertNil(BatteryMeter.reading([:]))
        XCTAssertNil(BatteryMeter.reading(["CurrentCapacity": 70, "MaxCapacity": 100, "Voltage": 11878]))
    }
}

final class AllSensorsTests: XCTestCase {
    /// The first letter of an SMC key says what it measures. Of the fan keys, only the speeds count.
    func testKindOfKey() {
        XCTAssertEqual(AllSensors.kind(ofKey: "TB0T"), .temperature)
        XCTAssertEqual(AllSensors.kind(ofKey: "PSTR"), .power)
        XCTAssertEqual(AllSensors.kind(ofKey: "VD0R"), .voltage)
        XCTAssertEqual(AllSensors.kind(ofKey: "IPBR"), .current)
        XCTAssertEqual(AllSensors.kind(ofKey: "F0Ac"), .fan)
        XCTAssertEqual(AllSensors.kind(ofKey: "F1Mx"), .fan)
        XCTAssertNil(AllSensors.kind(ofKey: "F0Md"))
        XCTAssertNil(AllSensors.kind(ofKey: "FNum"))
        XCTAssertNil(AllSensors.kind(ofKey: "BNum"))
        XCTAssertNil(AllSensors.kind(ofKey: ""))
    }

    /// macOS gives each named sensor a location code: four characters in a number.
    func testLocationCode() {
        XCTAssertEqual(AllSensors.code(1_414_541_666), "TP1b")
        XCTAssertEqual(AllSensors.code(1_414_410_350), "TN0n")
        XCTAssertEqual(AllSensors.code(0), "")
    }

    /// A key that two rows use lists both, each once.
    func testCombinesTheRowsOfEachKey() {
        let c = AllSensors.combine([("Tp01", "CPU"), ("Tp01", "Performance cores"), ("Tp01", "CPU"), ("TB0T", "Battery")])
        XCTAssertEqual(c["Tp01"], "CPU, Performance cores")
        XCTAssertEqual(c["TB0T"], "Battery")
    }
}

final class NeuralEngineFinderTests: XCTestCase {
    /// Values like those of an M2 Pro: Ta0V and Ta0W give 0 and 9.5 while the Neural Engine is off. The cores give a
    /// temperature in every step, a core sensor turns on only under CPU load, TCMz jumps to 256, and Ta0C turns on
    /// only in one reading.
    private func m2ProFinder(neuralWatts: Double = 1.6) -> NeuralEngineFinder {
        var f = NeuralEngineFinder()
        for (step, seconds) in [(StressTest.Step.cpu, 0.5), (.cpu, 2.5), (.cpu, 4.5), (.gpu, 0.5), (.gpu, 4.5)] {
            f.add(["Ta0V": 0, "Ta0W": 9.5, "Tp01": 55, "Tp09": step == .cpu ? 48 : 4, "TCMz": 256, "Ta0C": 0],
                  step: step, secondsIntoStep: seconds, neuralWatts: 0)
        }
        // At 1 s Vision is still loading its model. This reading is not used.
        f.add(["Ta0V": 0, "Ta0W": 9.5, "Tp01": 50, "Tp09": 4, "TCMz": 40, "Ta0C": 0],
              step: .neuralEngine, secondsIntoStep: 1, neuralWatts: 0.1)
        f.add(["Ta0V": 36.2, "Ta0W": 38.9, "Tp01": 50, "Tp09": 4, "TCMz": 40, "Ta0C": 30],
              step: .neuralEngine, secondsIntoStep: 3.1, neuralWatts: neuralWatts)
        f.add(["Ta0V": 38.0, "Ta0W": 41.3, "Tp01": 51, "Tp09": 4, "TCMz": 41, "Ta0C": 0],
              step: .neuralEngine, secondsIntoStep: 5.1, neuralWatts: neuralWatts)
        // Readings of the last step are not used.
        f.add(["Ta0V": 45, "Ta0W": 44, "Tp01": 60, "Tp09": 50, "TCMz": 42, "Ta0C": 50],
              step: .all, secondsIntoStep: 3, neuralWatts: neuralWatts)
        return f
    }

    func testFindsTheKeysThatTurnOnOnlyWithTheNeuralEngine() {
        let f = m2ProFinder()
        XCTAssertEqual(f.neuralReadings.count, 2)
        XCTAssertEqual(f.otherReadings.count, 5)
        XCTAssertEqual(f.keys(), ["Ta0V", "Ta0W"])
    }

    /// The "Find sensor" button reads the keys while idle instead of under CPU and GPU load.
    func testUsesIdleReadings() {
        var f = NeuralEngineFinder()
        f.add(["Ta0V": 0, "Ta0W": 9.5, "Tp01": 40], step: .idle, secondsIntoStep: 0.5, neuralWatts: 0)
        f.add(["Ta0V": 0, "Ta0W": 9.5, "Tp01": 41], step: .idle, secondsIntoStep: 2.5, neuralWatts: 0)
        f.add(["Ta0V": 36, "Ta0W": 39, "Tp01": 44], step: .neuralEngine, secondsIntoStep: 3.5, neuralWatts: 1.7)
        f.add(["Ta0V": 38, "Ta0W": 41, "Tp01": 45], step: .neuralEngine, secondsIntoStep: 5.5, neuralWatts: 1.8)
        XCTAssertEqual(f.otherReadings.count, 2)
        XCTAssertEqual(f.keys(), ["Ta0V", "Ta0W"])
    }

    func testCannotTellWhenTheNeuralEngineDidNotRun() {
        XCTAssertNil(m2ProFinder(neuralWatts: 0.05).keys())
    }

    func testCannotTellWithTooFewReadings() {
        XCTAssertNil(NeuralEngineFinder().keys())
        var f = NeuralEngineFinder()
        f.add(["Ta0V": 0], step: .cpu, secondsIntoStep: 1, neuralWatts: 0)
        f.add(["Ta0V": 38], step: .neuralEngine, secondsIntoStep: 4, neuralWatts: 1.5)
        XCTAssertNil(f.keys())
        // A test stopped before the Neural Engine step has no readings of it.
        var cpuOnly = NeuralEngineFinder()
        cpuOnly.add(["Ta0V": 0], step: .cpu, secondsIntoStep: 1, neuralWatts: 0)
        XCTAssertNil(cpuOnly.keys())
    }

    /// A chip whose Neural Engine sensors always give a temperature: nothing tells them apart, so nothing is found.
    func testFindsNothingWhenNoKeyTurnsOn() {
        var f = NeuralEngineFinder()
        f.add(["Ta0V": 30, "Tp01": 50], step: .cpu, secondsIntoStep: 2, neuralWatts: 0)
        f.add(["Ta0V": 31, "Tp01": 45], step: .neuralEngine, secondsIntoStep: 3, neuralWatts: 1.5)
        f.add(["Ta0V": 35, "Tp01": 44], step: .neuralEngine, secondsIntoStep: 5, neuralWatts: 1.5)
        XCTAssertEqual(f.keys(), [])
    }
}

final class StressTestTests: XCTestCase {
    /// With short steps the whole test takes about a second. The app gets each step and then nil.
    func testRunsTheStepsInOrder() {
        let test = StressTest(stepSeconds: 0.3)
        let done = expectation(description: "end")
        let steps = Steps()
        test.start { step in
            steps.add(step)
            if step == nil { done.fulfill() }
        }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(steps.all, StressTest.steps.map { Optional($0) } + [nil])
    }

    /// The search for the Neural Engine's sensors: an idle step of half the time, then the Neural Engine.
    func testRunsTheStepsOfTheSensorSearch() {
        let search = StressTest(steps: [.idle, .neuralEngine], stepSeconds: 0.4)
        XCTAssertEqual(search.seconds, 0.6, accuracy: 0.001)
        XCTAssertEqual(StressTest(steps: [.idle, .neuralEngine]).seconds, 12)
        let done = expectation(description: "end")
        let steps = Steps()
        search.start { step in
            steps.add(step)
            if step == nil { done.fulfill() }
        }
        wait(for: [done], timeout: 20)
        XCTAssertEqual(steps.all, [.idle, .neuralEngine, nil])
    }

    func testStopEndsTheTest() {
        let test = StressTest(stepSeconds: 30)
        let done = expectation(description: "end")
        let steps = Steps()
        test.start { step in
            steps.add(step)
            if step == nil { done.fulfill() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { test.stop() }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(steps.all, [.cpu, nil])
    }

    private final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [StressTest.Step?] = []
        var all: [StressTest.Step?] { lock.withLock { list } }
        func add(_ s: StressTest.Step?) { lock.withLock { list.append(s) } }
    }
}

final class PowerTests: XCTestCase {
    /// An Intel Mac without "PCPC" reads the CPU from "PC0R". A Mac with both reads only "PCPC".
    func testReadsTheFirstPowerKeyOfEachPart() {
        let without = PowerMeter.firstPresent(PowerMeter.smcKeys) { ["PC0R", "PSTR"].contains($0) }
        XCTAssertEqual(without.map(\.key), ["PC0R", "PSTR"])
        let both = PowerMeter.firstPresent(PowerMeter.smcKeys) { ["PCPC", "PC0R", "PCPG", "PSTR"].contains($0) }
        XCTAssertEqual(both.map(\.key), ["PCPC", "PCPG", "PSTR"])
    }

    func testAddsTheRestOfTheMacInDisplayOrder() {
        let r = PowerMeter.combine(chip: ["GPU": 1, "CPU": 3, "Memory": 0.5, "Neural Engine": 0],
                                   smc: [PowerReading(part: PowerMeter.total, watts: 10)])
        XCTAssertEqual(r.map(\.part), ["CPU", "GPU", "Memory", "Neural Engine", PowerMeter.rest, PowerMeter.total])
        XCTAssertEqual(r.first { $0.part == PowerMeter.rest }?.watts, 5.5)
        // The SMC total lags behind the chip, so the parts can add up to more than it for a moment. Then the total
        // is the sum of the parts.
        let over = PowerMeter.combine(chip: ["CPU": 12, "GPU": 3], smc: [PowerReading(part: PowerMeter.total, watts: 5)])
        XCTAssertEqual(over.first { $0.part == PowerMeter.rest }?.watts, 0)
        XCTAssertEqual(over.first { $0.part == PowerMeter.total }?.watts, 15)
        // With the rest from the median, the total is the sum of the parts.
        let smoothed = PowerMeter.withRest(r, rest: 4)
        XCTAssertEqual(smoothed.first { $0.part == PowerMeter.rest }?.watts, 4)
        XCTAssertEqual(smoothed.first { $0.part == PowerMeter.total }?.watts, 8.5)
        // A spike of one reading does not show.
        XCTAssertEqual(PowerMeter.median([7.0, 21.4, 6.9]), 7.0)
        XCTAssertEqual(PowerMeter.median([4.0, 6.0]), 5.0)
        XCTAssertNil(PowerMeter.median([]))
        // On Intel the SMC gives the CPU and the total, and there is no rest.
        // Intel with the chip's counters: the CPU from "PC0R" is replaced by the counters, and there is no rest.
        let counters = PowerMeter.combine(chip: ["CPU": 4.3, "GPU": 0.7],
                                          smc: [PowerReading(part: "CPU", watts: 8), PowerReading(part: PowerMeter.total, watts: 12)],
                                          addRest: false)
        XCTAssertEqual(counters.map(\.part), ["CPU", "GPU", PowerMeter.total])
        XCTAssertEqual(counters.map(\.watts), [4.3, 0.7, 12])
        let intel = PowerMeter.combine(chip: [:], smc: [PowerReading(part: "CPU", watts: 8), PowerReading(part: PowerMeter.total, watts: 20)])
        XCTAssertEqual(intel.map(\.part), ["CPU", PowerMeter.total])
    }

    func testPeaksKeepTheHighestPowerOfEachPart() {
        var p = PowerPeaks()
        XCTAssertTrue(p.add([PowerReading(part: "CPU", watts: 4), PowerReading(part: "GPU", watts: 1)]))
        XCTAssertTrue(p.add([PowerReading(part: "CPU", watts: 20)]))
        XCTAssertFalse(p.add([PowerReading(part: "CPU", watts: 5), PowerReading(part: "GPU", watts: 0.5)]))
        XCTAssertEqual(p.watts, ["CPU": 20, "GPU": 1])
        XCTAssertEqual(p.percent(PowerReading(part: "CPU", watts: 5)), 25)
        XCTAssertEqual(p.percent(PowerReading(part: "Memory", watts: 0.2)), 0)
        p.add([PowerReading(part: "Neural Engine", watts: 0)])
        XCTAssertEqual(p.percent(PowerReading(part: "Neural Engine", watts: 0)), 0)
        let saved = try! JSONDecoder().decode(PowerPeaks.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(saved, p)
    }

    /// On Apple silicon the chip counts the energy of the CPU. Busy cores use more power than idle ones.
    func testReadsTheChipPower() throws {
        try XCTSkipUnless(SMCReader.isAppleSilicon)
        _ = PowerMeter.read()
        Thread.sleep(forTimeInterval: 0.5)
        let idle = try XCTUnwrap(PowerMeter.read().first { $0.part == "CPU" }).watts
        let end = Date().addingTimeInterval(0.5)
        DispatchQueue.concurrentPerform(iterations: 4) { _ in
            var x = 0.0
            while Date() < end { x += sin(x) }
            XCTAssertFalse(x.isNaN)
        }
        let busy = try XCTUnwrap(PowerMeter.read().first { $0.part == "CPU" }).watts
        XCTAssertGreaterThan(busy, idle)
        XCTAssertLessThan(busy, 200)
        XCTAssertEqual(PowerMeter.read().map(\.part).first, "CPU")
        XCTAssertEqual(PowerMeter.read().map(\.part).last, PowerMeter.total)
    }
}

final class SpeedStepsTests: XCTestCase {
    /// Pairs of a speed and a voltage, 4 bytes each, little-endian.
    private func table(_ speeds: [UInt32]) -> [UInt8] {
        speeds.flatMap { v in [v, 800].flatMap { n in (0..<4).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } } }
    }

    func testReadsSpeedsInHzAndKHz() {
        XCTAssertEqual(SpeedSteps.speeds(table([912_000_000, 3_504_000_000])), [0.912, 3.504])  // M2 Pro, Hz
        XCTAssertEqual(SpeedSteps.speeds(table([1_020_000, 4_512_000])), [1.02, 4.512])  // M4, kHz
        XCTAssertEqual(SpeedSteps.speeds([]), [])
    }

    /// The tables of an M2 Pro with 17 steps for the performance cores and 6 for the efficiency cores.
    func testPicksTheFastestTableWithTheStepCount() {
        let p = [0.702, 0.948, 3.408, 3.504]
        let tables = [[0.912, 1.284, 2.256, 2.424], p, [0, 0.444, 1.338, 1.398], [0.552, 0.76, 1.2, 0.4]]
        XCTAssertEqual(SpeedSteps.pickTable(tables, steps: 4), p)
        XCTAssertNil(SpeedSteps.pickTable(tables, steps: 17))
        // Both kinds of cores with 4 steps. The table of the fastest cores is there twice, as on an M2 Pro.
        let both = SpeedSteps.pickTables(tables + [p], fastSteps: 4, efficiencySteps: 4)
        XCTAssertEqual(both.fast, p)
        XCTAssertEqual(both.efficiency, [0.912, 1.284, 2.256, 2.424])
        XCTAssertNil(SpeedSteps.pickTables(tables, fastSteps: 4, efficiencySteps: 0).efficiency)
    }

    func testHighestStepWithTime() {
        let steps = [0.7, 1.5, 2.7, 3.5]
        XCTAssertEqual(SpeedSteps.highestGHz(ticks: [100, 0, 5, 0], steps: steps), 2.7)
        XCTAssertEqual(SpeedSteps.highestGHz(ticks: [0, 0, 0, 1], steps: steps), 3.5)
        XCTAssertNil(SpeedSteps.highestGHz(ticks: [0, 0, 0, 0], steps: steps))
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
        XCTAssertEqual(apps[0].path, "/Applications/Google Chrome.app")
        XCTAssertEqual(apps[1].path, "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer")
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
            XCTAssertEqual(s.sensors.filter { ["CPU", "GPU", "Ecores"].contains($0.key) }.count, 3)
        }
    }

    /// Some keys of an M2 Pro. The "Tf" keys are not in a group on an M2.
    func testGroupsTheKeysOfAnM2Pro() {
        let keys = ["Tp01", "Tp1h", "Te04", "Te05", "Tg0f", "Tf04", "Tf06", "TB0T", "Th00", "Th1a", "Ta0V", "Ta0W", "Ta0C"]
        let g = SMCReader.groupKeys(keys, chip: "Apple M2 Pro")
        XCTAssertEqual(g["Neural"], ["Ta0V", "Ta0W"])
        XCTAssertEqual(g["Pcores"], ["Tp01", "Tp1h"])
        XCTAssertEqual(g["Ecores"], ["Te04", "Te05"])
        XCTAssertEqual(g["CPU"], ["Tp01", "Tp1h", "Te04", "Te05"])
        XCTAssertEqual(g["GPU"], ["Tg0f"])
        XCTAssertEqual(g["Heatsink"], ["Th00"])
        XCTAssertEqual(g["Memory"], [])
    }

    func testGroupsTheKeysOfOtherChips() {
        let m1 = SMCReader.groupKeys(["Tp01", "Tp09", "Tp0T", "Tg05", "Tm02", "Tm0p", "Ta0V"], chip: "Apple M1 Max")
        XCTAssertEqual(m1["Neural"], [])
        XCTAssertEqual(m1["Pcores"], ["Tp01"])
        XCTAssertEqual(m1["Ecores"], ["Tp09", "Tp0T"])
        XCTAssertEqual(m1["Memory"], ["Tm02"])
        let m3 = SMCReader.groupKeys(["Tf04", "Tf06", "Tf14", "Te05", "Tp01", "Tg0K"], chip: "Apple M3 Pro")
        XCTAssertEqual(m3["Pcores"], ["Tp01"])
        XCTAssertEqual(m3["Ecores"], ["Te05"])
        XCTAssertEqual(m3["GPU"], ["Tg0K"])
        XCTAssertEqual(m3["Memory"], [])
        XCTAssertEqual(SMCReader.groupKeys(["Tm0p", "Tm1p", "Tm00"], chip: "Apple M4 Pro")["Memory"], ["Tm0p", "Tm1p"])
        XCTAssertEqual(SMCReader.groupKeys(["Tm0p", "Tm00"], chip: "Apple M5 Pro")["Memory"], [])
        XCTAssertEqual(SMCReader.groupKeys(["Tp01"], chip: "Apple M13")["Pcores"], ["Tp01"])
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

/// A reading with only the CPU sensor keeps the other sensors of the last full reading.
final class SensorMergeTests: XCTestCase {
    func testMergeKeepsTheOtherSensors() {
        let old = [Sensor(key: "TC0P", name: "CPU", celsius: 50), Sensor(key: "TG0P", name: "GPU", celsius: 45)]
        let merged = Snapshot.merge([Sensor(key: "TC0P", name: "CPU", celsius: 70)], into: old)
        XCTAssertEqual(merged.map(\.celsius), [70, 45])
        XCTAssertEqual(Snapshot.merge([Sensor(key: "TC0P", name: "CPU", celsius: 70)], into: []).map(\.key), ["TC0P"])
    }
}
