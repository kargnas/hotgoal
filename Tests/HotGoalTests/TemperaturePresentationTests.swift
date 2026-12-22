import XCTest
@testable import HotGoalCore

final class TemperaturePresentationTests: XCTestCase {
    func testFirstRunTargetAppliesOnceOnTheApprovalEdge() {
        // A launch that already has an approved helper is not a fresh approval.
        XCTAssertFalse(FirstRunTarget.approvalJustLanded(previous: nil, isEnabled: true))
        XCTAssertTrue(FirstRunTarget.approvalJustLanded(previous: false, isEnabled: true))
        // Every poll after the edge must be quiet, or the user's own choice gets overwritten.
        XCTAssertFalse(FirstRunTarget.approvalJustLanded(previous: true, isEnabled: true))
        XCTAssertFalse(FirstRunTarget.approvalJustLanded(previous: true, isEnabled: false))

        // Fans are unknown for the first status round-trip after approval: wait, do not drop it.
        XCTAssertFalse(FirstRunTarget.shouldApply(
            pending: true, fanCount: 0, existingControl: nil, commandInFlight: false
        ))
        XCTAssertTrue(FirstRunTarget.shouldApply(
            pending: true, fanCount: 2, existingControl: nil, commandInFlight: false
        ))
        // Never stomp a control the user already picked, and never race a command in flight.
        XCTAssertFalse(FirstRunTarget.shouldApply(
            pending: true, fanCount: 2, existingControl: .noise(.quiet), commandInFlight: false
        ))
        XCTAssertFalse(FirstRunTarget.shouldApply(
            pending: true, fanCount: 2, existingControl: nil, commandInFlight: true
        ))
        XCTAssertFalse(FirstRunTarget.shouldApply(
            pending: false, fanCount: 2, existingControl: nil, commandInFlight: false
        ))

        // The default target has to be a value the menu can actually show as selected.
        XCTAssertTrue(FanControl.targetTemperatureChoices.contains(FirstRunTarget.celsius))
    }

    func testApprovalOverlayChipFlipsWindowBoundsAndStaysOnScreen() {
        // CGWindow reports top-left-origin bounds; Cocoa wants bottom-left.
        let settings = ApprovalOverlayPlacement.cocoaRect(
            fromWindowBounds: CGRect(x: 100, y: 80, width: 700, height: 600),
            primaryScreenHeight: 1000
        )
        XCTAssertEqual(settings, CGRect(x: 100, y: 320, width: 700, height: 600))

        let chipSize = CGSize(width: 268, height: 116)
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 942)
        let chip = ApprovalOverlayPlacement.chipFrame(
            settingsFrame: settings,
            chipSize: chipSize,
            visibleFrame: visible
        )
        // Centered on the content pane, not the whole window, and clear of the sidebar.
        XCTAssertEqual(chip.midX, settings.minX + ApprovalOverlayPlacement.sidebarWidth + (700 - 215) / 2)
        XCTAssertGreaterThan(chip.minX, settings.minX + ApprovalOverlayPlacement.sidebarWidth)
        // Below the window, never over the list it points at.
        XCTAssertEqual(chip.maxY, settings.minY - ApprovalOverlayPlacement.windowGap)

        // No room below: fall back inside the window rather than off-screen.
        let lowWindow = CGRect(x: 200, y: visible.minY + 4, width: 700, height: 600)
        let fallback = ApprovalOverlayPlacement.chipFrame(
            settingsFrame: lowWindow,
            chipSize: chipSize,
            visibleFrame: visible
        )
        XCTAssertEqual(fallback.minY, lowWindow.minY + ApprovalOverlayPlacement.bottomInset)

        // A Settings window hanging off the screen edge must not drag the chip off with it.
        let clamped = ApprovalOverlayPlacement.chipFrame(
            settingsFrame: CGRect(x: 1300, y: -400, width: 700, height: 600),
            chipSize: chipSize,
            visibleFrame: visible
        )
        XCTAssertEqual(clamped.minY, visible.minY + ApprovalOverlayPlacement.screenMargin)
        XCTAssertLessThanOrEqual(clamped.maxX, visible.maxX - ApprovalOverlayPlacement.screenMargin)
    }

    func testApprovalOverlayTrackerDismissesOnGrantAndOnLostSettingsWindow() {
        let frameA = CGRect(x: 0, y: 0, width: 700, height: 600)
        let frameB = frameA.offsetBy(dx: 40, dy: 0)

        var granted = ApprovalOverlayTracker(now: 0)
        XCTAssertEqual(granted.step(now: 0, isSatisfied: true, settingsFrame: frameA), .dismiss)

        // Settings is slow to launch: a window that has never appeared gets the longer grace.
        var slowLaunch = ApprovalOverlayTracker(now: 0)
        XCTAssertEqual(slowLaunch.step(now: 3.9, isSatisfied: false, settingsFrame: nil), .hold)
        XCTAssertEqual(slowLaunch.step(now: 4, isSatisfied: false, settingsFrame: nil), .dismiss)

        var tracker = ApprovalOverlayTracker(now: 0)
        XCTAssertEqual(tracker.step(now: 1, isSatisfied: false, settingsFrame: frameA), .reposition(frameA))
        // An unchanged frame must not snap a chip the user dragged aside.
        XCTAssertEqual(tracker.step(now: 1.5, isSatisfied: false, settingsFrame: frameA), .hold)
        XCTAssertEqual(tracker.step(now: 2, isSatisfied: false, settingsFrame: frameB), .reposition(frameB))
        XCTAssertEqual(tracker.step(now: 3, isSatisfied: false, settingsFrame: nil), .hold)
        XCTAssertEqual(tracker.step(now: 4, isSatisfied: false, settingsFrame: nil), .dismiss)
    }

    func testTemperatureBandsAtThresholdBoundaries() {
        let thresholds = TemperatureThresholds(warm: 38, hot: 43)

        XCTAssertEqual(TemperatureBand.classify(37.9, thresholds: thresholds), .cool)
        XCTAssertEqual(TemperatureBand.classify(38, thresholds: thresholds), .warm)
        XCTAssertEqual(TemperatureBand.classify(42.9, thresholds: thresholds), .warm)
        XCTAssertEqual(TemperatureBand.classify(43, thresholds: thresholds), .hot)
    }

    func testTemperaturePaletteInterpolatesAndClamps() {
        let cool = TemperaturePalette.color(for: 30)
        let healthy = TemperaturePalette.color(for: 35)
        let warm = TemperaturePalette.color(for: 40)
        let dangerous = TemperaturePalette.color(for: 45)

        XCTAssertEqual(TemperaturePalette.color(for: 0), cool)
        XCTAssertEqual(TemperaturePalette.color(for: 100), dangerous)
        XCTAssertEqual(TemperaturePalette.color(for: .nan), dangerous)
        XCTAssertEqual(cool.blue, 1, accuracy: 0.001)
        XCTAssertEqual(healthy.green, Double(0xE0) / 255, accuracy: 0.001)
        XCTAssertEqual(warm.red, 1, accuracy: 0.001)
        XCTAssertEqual(dangerous.green, Double(0x45) / 255, accuracy: 0.001)
        XCTAssertEqual(TemperaturePalette.mercuryTop(for: 25), 12, accuracy: 0.001)
        XCTAssertEqual(TemperaturePalette.mercuryTop(for: 50), 17, accuracy: 0.001)
    }

    func testThermalMotesConfigurationByTemperatureBand() {
        XCTAssertEqual(
            TemperatureBand.cool.thermalMotes,
            ThermalMotesConfiguration(count: 1, emitterCount: 2, cycleDuration: 2.8)
        )
        XCTAssertEqual(
            TemperatureBand.warm.thermalMotes,
            ThermalMotesConfiguration(count: 2, emitterCount: 2, cycleDuration: 2.2)
        )
        XCTAssertEqual(
            TemperatureBand.hot.thermalMotes,
            ThermalMotesConfiguration(count: 4, emitterCount: 4, cycleDuration: 1.2)
        )
    }

    func testFanControlsAreMutuallyExclusiveAndManualControlsRepeat() {
        XCTAssertEqual(NoiseMode.allCases, [.systemDefault, .quiet, .ultra])
        XCTAssertEqual(NoiseMode.systemDefault.title, "System Default")
        XCTAssertFalse(FanControl.noise(.systemDefault).requiresContinuousControl)
        XCTAssertTrue(FanControl.noise(.quiet).requiresContinuousControl)
        XCTAssertTrue(FanControl.noise(.ultra).requiresContinuousControl)
        XCTAssertTrue(FanControl.targetTemperature(40).requiresContinuousControl)
    }

    func testTargetTemperatureIsThePrimaryFanControlMenuSection() {
        XCTAssertEqual(
            FanControlMenuSection.primaryOrder,
            [.targetTemperature, .presets]
        )
        XCTAssertEqual(FanControlMenuSection.targetTemperature.title, "Maintain Target Temperature")
        XCTAssertEqual(FanControlMenuSection.presets.title, "Preset Fan Modes")
    }

    func testInvalidPersistedThresholdsFallBackToDefaults() {
        let restored = TemperatureThresholds(warm: 999, hot: -1)
        XCTAssertEqual(restored.warm, TemperatureThresholds.defaultWarm)
        XCTAssertEqual(restored.hot, TemperatureThresholds.defaultHot)

        let partlyValid = TemperatureThresholds(warm: 38, hot: 90)
        XCTAssertEqual(partlyValid.warm, 38)
        XCTAssertEqual(partlyValid.hot, TemperatureThresholds.defaultHot)
    }

    private let m4MaxFan = FanSnapshot(
        index: 0, currentRPM: 1_350, minimumRPM: 1_350, maximumRPM: 5_777, targetRPM: 1_350, mode: 1
    )

    func testEveryTargetReachesFullSpeedBeforeTheFirmwareSlowsTheCPU() {
        for target in FanControl.targetTemperatureChoices + [TargetTemperatureController.quietTarget] {
            func rpm(at caseCelsius: Double) -> Int {
                TargetTemperatureController.targets(
                    caseCelsius: caseCelsius, target: target, cpuAverage: 70, fans: [m4MaxFan]
                )[0]
            }
            XCTAssertEqual(rpm(at: target - 2), 1_350, "target \(target)")
            XCTAssert((1_351..<5_777).contains(rpm(at: target)), "target \(target)")
            XCTAssertEqual(rpm(at: TargetTemperatureController.caseLimit), 5_777, "target \(target)")
        }
    }

    func testEveryFanCoversItsWholeHardwareRange() {
        let fans = [(500, 2_500), (1_000, 4_900), (2_317, 7_826)].enumerated().map { index, range in
            FanSnapshot(
                index: index, currentRPM: range.0, minimumRPM: range.0, maximumRPM: range.1,
                targetRPM: range.0, mode: 1
            )
        }
        func targets(at caseCelsius: Double) -> [Int] {
            TargetTemperatureController.targets(caseCelsius: caseCelsius, target: 42, cpuAverage: nil, fans: fans)
        }
        XCTAssertEqual(targets(at: 40), fans.map(\.minimumRPM))
        XCTAssertEqual(targets(at: 44), fans.map(\.maximumRPM))
    }

    func testFansSpeedUpMoreGentlyNearMinimumSpeed() {
        func rpm(at caseCelsius: Double) -> Int {
            TargetTemperatureController.targets(
                caseCelsius: caseCelsius, target: 42, cpuAverage: nil, fans: [m4MaxFan]
            )[0]
        }
        let firstDegree = rpm(at: 41.5) - rpm(at: 40.5)
        let lastDegree = rpm(at: 43.5) - rpm(at: 42.5)
        XCTAssertLessThan(firstDegree * 2, lastDegree)
    }

    func testHotCPURaisesTheFansWhileTheCaseIsStillCool() {
        func rpm(caseCelsius: Double, cpu: Double?) -> Int {
            TargetTemperatureController.targets(
                caseCelsius: caseCelsius, target: 42, cpuAverage: cpu, fans: [m4MaxFan]
            )[0]
        }
        XCTAssertEqual(rpm(caseCelsius: 35, cpu: 85), 1_350)
        XCTAssert((1_351..<5_777).contains(rpm(caseCelsius: 35, cpu: 95)))
        XCTAssertEqual(rpm(caseCelsius: 35, cpu: 100), 5_777)
        // The hotter of the two decides, so an idle CPU never holds back a warm case.
        XCTAssertEqual(rpm(caseCelsius: 45, cpu: 40), 5_777)
        XCTAssertEqual(rpm(caseCelsius: 45, cpu: nil), 5_777)
    }

    func testTemperatureAverageNeedsTenConsecutiveOneSecondSamples() {
        var average = TemperatureAverage()
        for sample in 1..<10 {
            XCTAssertNil(average.append(Double(sample), at: Double(sample)))
        }
        XCTAssertEqual(average.append(10, at: 10), 5.5)
        XCTAssertNil(average.append(20, at: 20))
    }

    func testFanTargetStabilizerFadesFansInAndQuietsThemAtOnce() {
        // M4 Max MacBook Pro fan range.
        func fan(at rpm: Int) -> FanSnapshot {
            FanSnapshot(index: 0, currentRPM: rpm, minimumRPM: 1_350, maximumRPM: 5_777, targetRPM: rpm, mode: 1)
        }
        // Counts one-second control ticks until the limited target reaches the request.
        func secondsToReach(_ request: Int, from start: Int) -> Int {
            var stabilizer = FanTargetStabilizer()
            var target = start
            var seconds = 0
            while target != request, seconds < 600 {
                seconds += 1
                target = stabilizer.limitTargets([request], for: [fan(at: start)], at: Double(seconds))[0]
            }
            return seconds
        }

        let fadeIn = secondsToReach(5_777, from: 1_350)
        XCTAssert((45...90).contains(fadeIn), "fade-in took \(fadeIn) s")
        // A lower request lands on the first tick, even from maximum straight to minimum.
        XCTAssertEqual(secondsToReach(1_350, from: 5_777), 1)
    }

    func testFanTargetStabilizerNeverJumpsAfterGapsOrFromAStoppedFan() {
        let fan = FanSnapshot(index: 0, currentRPM: 1_500, minimumRPM: 1_350, maximumRPM: 5_777, targetRPM: 1_500, mode: 1)

        // A wake gap moves the fans no further than two seconds of ramping.
        var afterGap = FanTargetStabilizer()
        var afterTwoSeconds = FanTargetStabilizer()
        _ = afterGap.limitTargets([4_000], for: [fan], at: 0)
        _ = afterTwoSeconds.limitTargets([4_000], for: [fan], at: 0)
        XCTAssertEqual(
            afterGap.limitTargets([4_000], for: [fan], at: 100),
            afterTwoSeconds.limitTargets([4_000], for: [fan], at: 2)
        )

        // Speed-proportional steps must still move a fan that reports 0 RPM.
        let stopped = FanSnapshot(index: 0, currentRPM: 0, minimumRPM: 0, maximumRPM: 5_777, targetRPM: 0, mode: 1)
        var stabilizer = FanTargetStabilizer()
        XCTAssertGreaterThan(stabilizer.limitTargets([5_777], for: [stopped], at: 0)[0], 0)
    }

    func testFanSnapshotValidationRejectsUnsafeRanges() {
        let validFan = FanSnapshot(
            index: 0,
            currentRPM: 2_000,
            minimumRPM: 0,
            maximumRPM: 6_000,
            targetRPM: 4_200,
            mode: 1
        )
        let invalidFan = FanSnapshot(
            index: 0,
            currentRPM: 2_000,
            minimumRPM: 6_000,
            maximumRPM: 1_500,
            targetRPM: 4_200,
            mode: 1
        )

        XCTAssertTrue(validFan.isValid)
        XCTAssertFalse(invalidFan.isValid)
        XCTAssertEqual(
            try FanControlCodec.decodeStatus(
                FanControlCodec.encode(FanControlStatus(control: .noise(.ultra), fans: [validFan]))
            ),
            FanControlStatus(control: .noise(.ultra), fans: [validFan])
        )
        XCTAssertThrowsError(
            try FanControlCodec.decodeStatus(
                FanControlCodec.encode(FanControlStatus(control: .noise(.ultra), fans: [invalidFan]))
            )
        )
        XCTAssertEqual(
            try FanControlCodec.decodeControl(FanControlCodec.encode(.targetTemperature(40))),
            .targetTemperature(40)
        )
        XCTAssertThrowsError(
            try FanControlCodec.decodeControl(JSONEncoder().encode(FanControl.targetTemperature(90)))
        )
    }

    func testTemperatureLogThrottlesSamplesAndDeletesExpiredFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let now = Date(timeIntervalSince1970: 1_000_000)
        let expired = directory.appendingPathComponent("expired.csv")
        try Data().write(to: expired)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-TemperatureCSVLog.retention - 1)],
            ofItemAtPath: expired.path
        )
        let unrelated = directory.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unrelated)
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-TemperatureCSVLog.retention - 1)],
            ofItemAtPath: unrelated.path
        )

        let log = TemperatureCSVLog(directoryURL: directory)
        log.record(targetCelsius: 40, actualCelsius: 45, at: now)
        log.record(targetCelsius: 40, actualCelsius: 44, at: now.addingTimeInterval(1))
        log.record(targetCelsius: 40, actualCelsius: 43, at: now.addingTimeInterval(2))

        XCTAssertFalse(FileManager.default.fileExists(atPath: expired.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        let csvFile = try XCTUnwrap(
            FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .first { $0.pathExtension == "csv" }
        )
        let contents = try String(contentsOf: csvFile, encoding: .utf8)
        XCTAssertEqual(contents.split(separator: "\n").count, 4)
        XCTAssertTrue(contents.contains("40.0,45.0"))
        XCTAssertTrue(contents.contains("40.0,44.0"))
        XCTAssertTrue(contents.contains("40.0,43.0"))
        XCTAssertTrue(try log.contents().contains("target_celsius,actual_celsius"))
    }

    func testCodeSigningRequirementRejectsInjectedIdentifiers() {
        XCTAssertNoThrow(try CodeSigningRequirement(
            identifier: fanHelperBundleIdentifier,
            teamID: "6YQH3QFFK8"
        ))
        XCTAssertThrowsError(try CodeSigningRequirement(
            identifier: #"as.kargn.Helper\" or true"#,
            teamID: "6YQH3QFFK8"
        ))
        XCTAssertThrowsError(try CodeSigningRequirement(
            identifier: fanHelperBundleIdentifier,
            teamID: "INVALID"
        ))
    }
}
