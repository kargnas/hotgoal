import XCTest
@testable import HotGoalCore

final class FanServiceTests: XCTestCase {
    func testTemperatureGapDuringSleepKeepsTargetControl() throws {
        // Sleep and wake can leave either temperature unreadable.
        for loseReading in [
            { (hardware: FakeFanHardware) in hardware.caseCelsius = nil },
            { (hardware: FakeFanHardware) in hardware.cpuCelsius = nil },
        ] {
            let hardware = FakeFanHardware()
            let service = FanService(hardware: hardware)
            let target = FanControl.targetTemperature(40)
            try service.setControl(FanControlCodec.encode(target)).get()

            loseReading(hardware)
            service.reconcile()
            XCTAssertEqual(try FanControlCodec.decodeStatus(service.status().get()).control, target)
            // macOS drives the fans while the helper cannot measure.
            XCTAssertEqual(hardware.automaticRestores, 1)

            // Once readings return, the helper resumes the target without a new command from the app.
            hardware.caseCelsius = 41
            hardware.cpuCelsius = 70
            let writesBeforeResume = hardware.writtenTargets.count
            service.reconcile()
            XCTAssertEqual(hardware.writtenTargets.count, writesBeforeResume + 1)
        }
    }

    func testMacWithoutCaseSensorsStaysOnAutomaticControl() throws {
        let hardware = FakeFanHardware()
        hardware.caseCelsius = nil
        let service = FanService(hardware: hardware)

        for control in [FanControl.targetTemperature(42), .noise(.quiet)] {
            XCTAssertThrowsError(try service.setControl(FanControlCodec.encode(control)).get())
            XCTAssertNil(try FanControlCodec.decodeStatus(service.status().get()).control)
        }
        XCTAssertEqual(hardware.writtenTargets, [])
        XCTAssertEqual(hardware.automaticRestores, 2)
    }

    func testControlStartsOnAFanThatMacOSHasStopped() throws {
        let hardware = FakeFanHardware()
        hardware.currentRPM = 0
        let service = FanService(hardware: hardware)

        for control in [FanControl.targetTemperature(42), .noise(.quiet)] {
            try service.setControl(FanControlCodec.encode(control)).get()
            XCTAssertEqual(hardware.writtenTargets.last, [1_000])
        }

        hardware.caseCelsius = TargetTemperatureController.caseLimit
        try service.setControl(FanControlCodec.encode(.targetTemperature(42))).get()
        let firstStep = try XCTUnwrap(hardware.writtenTargets.last?.first)
        XCTAssert((1_001..<1_100).contains(firstStep))
    }

    func testRaisingTheTargetQuietsTheFansInTheSameCall() throws {
        let hardware = FakeFanHardware()
        hardware.caseCelsius = 39
        let service = FanService(hardware: hardware)
        try service.setControl(FanControlCodec.encode(.targetTemperature(36))).get()
        XCTAssertGreaterThan(try XCTUnwrap(hardware.writtenTargets.last?.first), 2_000)

        try service.setControl(FanControlCodec.encode(.targetTemperature(42))).get()
        XCTAssertEqual(hardware.writtenTargets.last, [1_000])
    }

    func testQuietHoldsTheMinimumOnlyWhileTheCaseIsBelowItsLimit() throws {
        let hardware = FakeFanHardware()
        let service = FanService(hardware: hardware)
        hardware.caseCelsius = 41
        try service.setControl(FanControlCodec.encode(.noise(.quiet))).get()
        XCTAssertEqual(hardware.writtenTargets.last, [1_000])

        hardware.caseCelsius = TargetTemperatureController.caseLimit
        try service.setControl(FanControlCodec.encode(.noise(.quiet))).get()
        XCTAssertGreaterThan(try XCTUnwrap(hardware.writtenTargets.last?.first), 2_000)
    }

    func testSustainedCPUHeatReachesTheFansThroughTheService() throws {
        let hardware = FakeFanHardware()
        hardware.caseCelsius = 35
        hardware.cpuCelsius = 100
        let service = FanService(hardware: hardware)
        try service.setControl(FanControlCodec.encode(.targetTemperature(42))).get()
        XCTAssertEqual(hardware.writtenTargets.last, [1_000])

        for _ in 1..<TemperatureAverage.sampleCount { service.reconcile() }
        // Applying the control again restarts the ramp from the 2,000 RPM the fake fan reports, so
        // the first write above it is one gradual step and not a jump to the 5,000 RPM maximum.
        try service.setControl(FanControlCodec.encode(.targetTemperature(42))).get()
        let firstStep = try XCTUnwrap(hardware.writtenTargets.last?.first)
        XCTAssertGreaterThan(firstStep, 2_000)
        XCTAssertLessThan(firstStep, 2_200)
    }
}

private final class FakeFanHardware: FanHardware {
    var caseCelsius: Double? = 40
    var cpuCelsius: Double? = 70
    var currentRPM = 2000
    private(set) var automaticRestores = 0
    private(set) var writtenTargets: [[Int]] = []

    func caseTemperature() -> Double? { caseCelsius }

    func cpuTemperature() -> Double? { cpuCelsius }

    func fanSnapshots() throws -> [FanSnapshot] {
        [FanSnapshot(index: 0, currentRPM: currentRPM, minimumRPM: 1000, maximumRPM: 5000, targetRPM: 2000, mode: 1)]
    }

    func setFanPercentage(_ percentage: Int) throws {}

    /// Like `SMCReader`, accepts no target outside the fan's range.
    func setFanTargets(_ targets: [Int]) throws {
        guard targets.allSatisfy({ (1000...5000).contains($0) }) else { throw SMCReader.ReaderError.invalidFan }
        writtenTargets.append(targets)
    }

    func restoreAutomatic() throws { automaticRestores += 1 }
}
