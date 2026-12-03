import Testing
@testable import FTMSKit

struct ControlPointTests {
    @Test func encodesEachRequest() throws {
        #expect(ControlPointRequest.requestControl.encoded() == [0x00])
        #expect(ControlPointRequest.setTargetSpeed(centi: 250).encoded() == [0x02, 0xFA, 0x00])
        #expect(ControlPointRequest.setTargetInclination(deci: -15).encoded() == [0x03, 0xF1, 0xFF])
        #expect(ControlPointRequest.startOrResume.encoded() == [0x07])
        #expect(ControlPointRequest.stop.encoded() == [0x08, 0x01])
        #expect(ControlPointRequest.pause.encoded() == [0x08, 0x02])
        for request in [ControlPointRequest.requestControl, .reset, .setTargetSpeed(centi: 300), .setTargetInclination(deci: 40), .startOrResume, .stop, .pause] {
            #expect(try ControlPointRequest.decode(request.encoded()) == request)
        }
    }

    @Test(arguments: [
        (UInt8(0x01), ControlPointResultCode.success),
        (0x02, .opcodeNotSupported),
        (0x03, .invalidParameter),
        (0x04, .operationFailed),
        (0x05, .controlNotPermitted),
    ])
    func decodesResultCodes(raw: UInt8, code: ControlPointResultCode) throws {
        let response = try #require(try ControlPointResponse.decode([0x80, 0x00, raw]))
        #expect(response.requestOpcode == 0x00)
        #expect(response.result == code)
        #expect(response.succeeded == (code == .success))
        #expect(response.encoded() == [0x80, 0x00, raw])
    }

    @Test func requestControlSuccessIs800001() throws {
        let response = try #require(try ControlPointResponse.decode([0x80, 0x00, 0x01]))
        #expect(response.succeeded)
        #expect(try ControlPointResponse.decode([0x81, 0x00, 0x01]) == nil)
    }

    @Test func targetsAreClampedAndRefused() throws {
        let range = SpeedRange(minimumCenti: 100, maximumCenti: 1000, incrementCenti: 10)
        #expect(try ControlTargets.speed(254, range: range) == 250)
        #expect(throws: ControlTargetError.outOfRange) { try ControlTargets.speed(1200, range: range) }
        #expect(throws: ControlTargetError.outOfRange) { try ControlTargets.speed(50, range: range) }
        #expect(throws: ControlTargetError.noRange) { try ControlTargets.speed(300, range: nil) }
        // The published Y5 limits apply only when passed explicitly.
        #expect(try ControlTargets.speed(1000, range: .publishedY5) == 1000)
        #expect(SpeedRange.publishedY5.isPublishedFallback)
        #expect(try ControlTargets.inclination(150, range: .publishedY5) == 150)
        #expect(throws: ControlTargetError.outOfRange) { try ControlTargets.inclination(160, range: .publishedY5) }
        #expect(throws: ControlTargetError.outOfRange) { try ControlTargets.inclination(-5, range: .publishedY5) }
    }

    @Test func oneProcedureAtATimeAndStopIsNext() throws {
        var gate = ControlPointGate()
        #expect(throws: ControlPointGate.Refusal.indicationsNotEnabled) { try gate.begin(.requestControl, atMs: 0) }
        gate.indicationsEnabled = true
        #expect(try gate.begin(.setTargetSpeed(centi: 300), atMs: 0) == [0x02, 0x2C, 0x01])
        #expect(throws: ControlPointGate.Refusal.procedureAlreadyInProgress) { try gate.begin(.setTargetSpeed(centi: 400), atMs: 10) }
        #expect(throws: ControlPointGate.Refusal.procedureAlreadyInProgress) { try gate.begin(.stop, atMs: 20) }
        #expect(gate.queuedStop)
        // The set-speed fails; Stop is still the next write.
        let result = gate.receive(ControlPointResponse(requestOpcode: 0x02, rawResult: 0x04), atMs: 100)
        #expect(result.outcome == .failed(.setTargetSpeed(centi: 300), .operationFailed))
        #expect(result.next == [0x08, 0x01])
        let stop = gate.receive(ControlPointResponse(requestOpcode: 0x08, rawResult: 0x01), atMs: 150)
        #expect(stop.outcome == .succeeded(.stop))
    }

    @Test func procedureTimesOutAfterThreeSeconds() throws {
        var gate = ControlPointGate()
        gate.indicationsEnabled = true
        _ = try gate.begin(.startOrResume, atMs: 0)
        #expect(gate.checkTimeout(nowMs: 2999).outcome == nil)
        #expect(gate.checkTimeout(nowMs: 3000).outcome == .timedOut(.startOrResume))
        gate.dropPermission()
        #expect(gate.open == nil)
    }
}

struct StatusAndRangeTests {
    @Test func machineStatusOpcodes() throws {
        #expect(try MachineStatus.parse([0x02, 0x01]) == .stoppedOrPausedByUser(.stop))
        #expect(try MachineStatus.parse([0x02, 0x02]) == .stoppedOrPausedByUser(.pause))
        #expect(try MachineStatus.parse([0x03]) == .stoppedBySafetyKey)
        #expect(try MachineStatus.parse([0x04]) == .startedOrResumedByUser)
        #expect(try MachineStatus.parse([0x05, 0x2C, 0x01]) == .targetSpeedChanged(centi: 300))
        #expect(try MachineStatus.parse([0x06, 0x28, 0x00]) == .targetInclineChanged(deci: 40))
        #expect(try MachineStatus.parse([0xFF]) == .controlPermissionLost)
        #expect(try MachineStatus.parse([0x01]) == .reset)
        #expect(try MachineStatus.parse([0x0C, 0x01]) == .other(opcode: 0x0C, parameter: [0x01]))
    }

    @Test func trainingStatus() throws {
        let idle = try TrainingStatus.parse([0x00, 0x01])
        #expect(idle.value == .idle)
        #expect(idle.value.suggestsWalking == false)
        let manual = try TrainingStatus.parse([0x01, 0x0D, 0x51, 0x53])
        #expect(manual.value == .manualMode)
        #expect(manual.text == "QS")
        #expect(manual.value.suggestsWalking == true)
    }

    @Test func featureMasks() throws {
        let features = try FitnessMachineFeatures.parse([0x0C, 0x12, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00])
        #expect(features.totalDistance)
        #expect(features.inclination)
        #expect(features.expendedEnergy)
        #expect(features.elapsedTime)
        #expect(!features.heartRate)
        #expect(features.speedTarget)
        #expect(features.inclinationTarget)
    }

    @Test func ranges() throws {
        let speed = try SpeedRange.parse([0x64, 0x00, 0xE8, 0x03, 0x0A, 0x00])
        #expect(speed == SpeedRange(minimumCenti: 100, maximumCenti: 1000, incrementCenti: 10))
        let incline = try InclinationRange.parse([0x00, 0x00, 0x96, 0x00, 0x0A, 0x00])
        #expect(incline == InclinationRange(minimumDeci: 0, maximumDeci: 150, incrementDeci: 10))
        #expect(incline.validated(44) == 40)
        #expect(incline.validated(46) == 50)
    }

    @Test func advertisementRanking() throws {
        let y5 = AdvertisementSummary(
            serviceUUIDs: ["1826"],
            manufacturerData: try #require(Hex.bytes("4B1300CB38E6535041585632574C")),
            fitnessMachineServiceData: [0x01, 0x01, 0x00],
            rssi: -70
        )
        let other = AdvertisementSummary(serviceUUIDs: ["1826"], rssi: -40)
        let named = AdvertisementSummary(name: "WalkingPad", rssi: -30)
        #expect(PadDetector.containsY5Marker(y5))
        #expect(!PadDetector.containsY5Marker(other))
        #expect(PadDetector.rank(y5) > PadDetector.rank(other))
        #expect(PadDetector.rank(other) > PadDetector.rank(named))
        #expect(FitnessMachineServiceData.parse([0x01, 0x01, 0x00]) == FitnessMachineServiceData(available: true, treadmill: true))
        #expect(PadDetector.advertisesFitnessMachine(AdvertisementSummary(serviceUUIDs: [FTMSUUID.expanded("1826")])))
    }
}
