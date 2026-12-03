import Testing
@testable import FTMSKit

struct LogbookTests {
    @Test func streakCountsBackFromTodayOrYesterday() {
        #expect(Streak.current(days: [10, 9, 8, 6], today: 10) == 3)
        #expect(Streak.current(days: [9, 8], today: 10) == 2)
        #expect(Streak.current(days: [8], today: 10) == 0)
        #expect(Streak.current(days: [], today: 10) == 0)
        #expect(Streak.longest(days: [1, 2, 3, 7, 8, 10]) == 3)
    }

    @Test func nudgeNeedsBothShortDistanceAndShortTime() {
        #expect(NudgeRule.isNudge(distanceM: 19, movingTimeMs: 44_000))
        #expect(!NudgeRule.isNudge(distanceM: 20, movingTimeMs: 10_000))
        #expect(!NudgeRule.isNudge(distanceM: 5, movingTimeMs: 45_000))
    }

    @Test func milestonesEachWholeUnitAndTheGoalOnce() {
        var tracker = MilestoneTracker(dailyGoalM: 2500, todayBeforeWalkM: 1000)
        #expect(tracker.update(walkM: 400).isEmpty)
        #expect(tracker.update(walkM: 1000) == [.wholeUnit(1)])
        #expect(tracker.update(walkM: 1200).isEmpty)
        #expect(tracker.update(walkM: 1500) == [.dailyGoalReached])
        #expect(tracker.update(walkM: 2000) == [.wholeUnit(2)])
        var miles = MilestoneTracker(unitMillimetres: 1_609_344)
        #expect(miles.update(walkM: 1600).isEmpty)
        #expect(miles.update(walkM: 1610) == [.wholeUnit(1)])
        var met = MilestoneTracker(dailyGoalM: 500, todayBeforeWalkM: 900)
        #expect(met.update(walkM: 100).isEmpty)
    }

    @Test func healthPlanWritesTheDeltaAndOnlyTrustedElevation() throws {
        // The December capture: 60 m, 5 kcal, unverified 0 %.
        let y5 = try #require(HealthWorkoutPlan.make(
            isPractice: false, distanceM: 60, avgSpeedTimeWeightedCenti: 245, runningThresholdCenti: 800,
            energyKcal: 5, inclineSource: .unverified, avgInclineDeci: 0, elevationGainMm: nil, elevationLossMm: nil
        ))
        #expect(y5.activity == .walking)
        #expect(y5.distanceM == 60)
        #expect(y5.energyKcal == 5)
        #expect(y5.elevationAscendedM == nil)
        #expect(y5.averageInclinePercent == nil)

        let ramp = try #require(HealthWorkoutPlan.make(
            isPractice: false, distanceM: 3000, avgSpeedTimeWeightedCenti: 850, runningThresholdCenti: 800,
            energyKcal: nil, inclineSource: .reported, avgInclineDeci: 35, elevationGainMm: 104_500, elevationLossMm: 0
        ))
        #expect(ramp.activity == .running)
        #expect(ramp.elevationAscendedM == 104.5)
        #expect(ramp.elevationDescendedM == nil)
        #expect(ramp.averageInclinePercent == 3.5)
        #expect(ramp.inclineSource == .reported)

        #expect(HealthWorkoutPlan.make(
            isPractice: true, distanceM: 60, avgSpeedTimeWeightedCenti: 245, runningThresholdCenti: 800,
            energyKcal: 5, inclineSource: .unverified, avgInclineDeci: 0, elevationGainMm: nil, elevationLossMm: nil
        ) == nil)
    }
}

struct BeltControllerTests {
    private func ready() -> BeltController {
        var belt = BeltController()
        belt.enabled = true
        belt.speedRange = SpeedRange(minimumCenti: 100, maximumCenti: 1000, incrementCenti: 10)
        belt.inclinationRange = InclinationRange(minimumDeci: 0, maximumDeci: 150, incrementDeci: 10)
        belt.didConnect()
        belt.indicationsChanged(enabled: true)
        return belt
    }

    @Test func offUntilEnabledAndIndicationsOn() {
        var belt = BeltController()
        #expect(belt.send(.stop, atMs: 0) == .refused(.notEnabled))
        belt.enabled = true
        #expect(belt.send(.stop, atMs: 0) == .refused(.notConnected))
        belt.didConnect()
        #expect(belt.send(.stop, atMs: 0) == .refused(.indicationsNotEnabled))
    }

    @Test func requestControlThenStartAfterConfirmation() {
        var belt = ready()
        #expect(belt.send(.start, atMs: 0) == .needsConfirmation(.start))
        #expect(belt.send(.start, confirmed: true, atMs: 0) == .write([0x00]))
        let granted = belt.receive(indication: [0x80, 0x00, 0x01], atMs: 50)
        #expect(granted.events == [.permissionGranted])
        #expect(granted.next == [0x07])
        let started = belt.receive(indication: [0x80, 0x07, 0x01], atMs: 100)
        #expect(started.events == [.succeeded(.start)])
        // A later resume in the same connection does not ask again.
        #expect(belt.send(.start, atMs: 200) == .write([0x07]))
    }

    @Test func targetsAreClampedOrRefused() {
        var belt = ready()
        _ = belt.send(.stop, atMs: 0)
        _ = belt.receive(indication: [0x80, 0x00, 0x01], atMs: 10)
        _ = belt.receive(indication: [0x80, 0x08, 0x01], atMs: 20)
        #expect(belt.send(.setSpeed(centi: 1200), atMs: 30) == .refused(.outOfRange))
        #expect(belt.send(.setIncline(deci: 14), atMs: 30) == .write([0x03, 0x0A, 0x00]))
        _ = belt.receive(indication: [0x80, 0x03, 0x01], atMs: 40)
        belt.speedRange = nil
        #expect(belt.send(.setSpeed(centi: 300), atMs: 50) == .refused(.noRange))
        belt.features = FitnessMachineFeatures(machine: 0, target: 0)
        belt.speedRange = .publishedY5
        #expect(belt.send(.setSpeed(centi: 300), atMs: 50) == .refused(.notSupported))
    }

    @Test func stopIsTheNextProcedureAndDropsTheQueuedTarget() {
        var belt = ready()
        _ = belt.send(.stop, atMs: 0)
        _ = belt.receive(indication: [0x80, 0x00, 0x01], atMs: 10)
        _ = belt.receive(indication: [0x80, 0x08, 0x01], atMs: 20)
        #expect(belt.send(.setSpeed(centi: 300), atMs: 30) == .write([0x02, 0x2C, 0x01]))
        #expect(belt.send(.setSpeed(centi: 400), atMs: 40) == .refused(.procedureAlreadyInProgress))
        #expect(belt.send(.stop, atMs: 50) == .queued)
        // The set-speed fails; Stop still goes out next.
        let failed = belt.receive(indication: [0x80, 0x02, 0x04], atMs: 60)
        #expect(failed.events == [.failed(.setSpeed(centi: 300), .operationFailed)])
        #expect(failed.next == [0x08, 0x01])
        #expect(belt.receive(indication: [0x80, 0x08, 0x01], atMs: 70).events == [.succeeded(.stop)])
    }

    @Test func disconnectClearsPermissionAndNeverRestarts() {
        var belt = ready()
        _ = belt.send(.start, confirmed: true, atMs: 0)
        _ = belt.receive(indication: [0x80, 0x00, 0x01], atMs: 10)
        _ = belt.receive(indication: [0x80, 0x07, 0x01], atMs: 20)
        belt.didDisconnect(beltWasMoving: true)
        #expect(!belt.hasPermission)
        #expect(belt.beltMayBeMoving)
        belt.didConnect()
        belt.indicationsChanged(enabled: true)
        // The next Start of the new connection asks again.
        #expect(belt.send(.start, atMs: 30) == .needsConfirmation(.start))
    }

    @Test func permissionLostAndTimeouts() {
        var belt = ready()
        _ = belt.send(.pause, atMs: 0)
        let timedOut = belt.tick(nowMs: 3000)
        #expect(timedOut.events == [.timedOut(nil)])
        _ = belt.send(.pause, atMs: 4000)
        _ = belt.receive(indication: [0x80, 0x00, 0x01], atMs: 4010)
        _ = belt.receive(indication: [0x80, 0x08, 0x01], atMs: 4020)
        #expect(belt.machineStatus(.controlPermissionLost) == [.permissionLost])
        #expect(belt.send(.stop, atMs: 5000) == .write([0x00]))
        let refused = belt.receive(indication: [0x80, 0x00, 0x05], atMs: 5010)
        #expect(refused.events == [.permissionRefused(.controlNotPermitted)])
        #expect(refused.next == nil)
    }
}

struct CaptureFileTests {
    @Test func twoColumnFixtureIsTreadmillData() throws {
        let lines = CaptureFile.parse("""
        # header
        12:43:07.380 8C04C800FE0600000000008F000000001609
        12:43:08.38 8C04C800FE0600000000008F000000001709  # trailing comment
        """)
        #expect(lines.count == 2)
        #expect(lines[0].characteristic == "2ACD")
        #expect(lines[0].msOfDay == (12 * 3600 + 43 * 60 + 7) * 1000 + 380)
        #expect(lines[1].msOfDay - lines[0].msOfDay == 1000)
        #expect(CaptureFile.events(lines).map(\.atMs) == [0, 1000])
    }

    @Test func threeColumnRoundTripKeepsWritesOutOfTheReplay() {
        let lines = [
            CaptureLine(msOfDay: 1000, characteristic: "2ACC", bytes: [0x0C, 0x12, 0, 0, 3, 0, 0, 0]),
            CaptureLine(msOfDay: 1500, characteristic: ">2AD9", bytes: [0x00]),
            CaptureLine(msOfDay: 1600, characteristic: "2AD9", bytes: [0x80, 0x00, 0x01]),
            CaptureLine(msOfDay: 2000, characteristic: "2ADA", bytes: [0x04]),
            CaptureLine(msOfDay: 86_399_999, characteristic: "2ACD", bytes: [0x00, 0x00, 0x2C, 0x01]),
        ]
        let text = CaptureFile.format(lines, header: ["pad: Y5"])
        #expect(text.hasPrefix("# pad: Y5\n00:00:01.000 2ACC 0C12000003000000\n"))
        #expect(text.contains("23:59:59.999 2ACD"))
        #expect(CaptureFile.parse(text) == lines)
        let events = CaptureFile.events(lines)
        #expect(events == [
            .machineStatus(atMs: 1000, bytes: [0x04]),
            .treadmillData(atMs: 86_398_999, bytes: [0x00, 0x00, 0x2C, 0x01]),
        ])
        #expect(lines[1].isWrite)
    }

    @Test func requestControlAloneForTheBringUp() {
        var belt = BeltController()
        belt.enabled = true
        belt.didConnect()
        belt.indicationsChanged(enabled: true)
        #expect(belt.requestControl(atMs: 0) == .write([0x00]))
        #expect(belt.requestControl(atMs: 10) == .refused(.procedureAlreadyInProgress))
        let granted = belt.receive(indication: [0x80, 0x00, 0x01], atMs: 20)
        #expect(granted.events == [.permissionGranted])
        #expect(granted.next == nil)
        #expect(belt.hasPermission)
    }
}
