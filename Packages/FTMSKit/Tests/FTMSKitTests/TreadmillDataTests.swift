import Testing
@testable import FTMSKit

struct TreadmillDataTests {
    @Test func firstY5PayloadDecodes() throws {
        let bytes = try #require(Hex.bytes("8C04 C800 FE06 0000 0000 008F 0000 0000 1609"))
        #expect(bytes.count == 18)
        let data = try TreadmillDataParser.parse(bytes)
        #expect(data.flags.rawValue == 0x048C)
        #expect(data.instantaneousSpeedCenti == 200)
        #expect(data.totalDistanceM == 1790)
        #expect(data.inclinationFieldPresent)
        #expect(data.inclinationDeci == 0)
        #expect(data.rampAngleDeci == 0)
        #expect(data.totalEnergyKcal == 143)
        #expect(data.energyPerHourKcal == 0)
        #expect(data.energyPerMinuteKcal == 0)
        #expect(data.elapsedTimeS == 2326)
        #expect(data.averageSpeedCenti == nil)
        #expect(data.remainingTimeS == nil)
        #expect(data.heartRateBPM == nil)
        #expect(data.positiveElevationGainDeciM == nil)
        #expect(data.paceWidth == nil)
    }

    @Test(arguments: [(UInt16(0x0064), 100), (0x03E8, 1000), (0x00C8, 200)])
    func speedScale(raw: UInt16, centi: Int) throws {
        let data = try TreadmillDataParser.parse([0x00, 0x00, UInt8(raw & 0xFF), UInt8(raw >> 8)])
        #expect(data.instantaneousSpeedCenti == centi)
    }

    @Test func eachFlagAddsItsWidth() throws {
        let widths: [(TreadmillDataFlags, Int)] = [
            (.averageSpeed, 2), (.totalDistance, 3), (.inclination, 4), (.elevationGain, 4),
            (.expendedEnergy, 5), (.heartRate, 1), (.metabolicEquivalent, 1), (.elapsedTime, 2),
            (.remainingTime, 2), (.forceAndPower, 4),
        ]
        for (flag, width) in widths {
            var bytes: [UInt8] = [UInt8(flag.rawValue & 0xFF), UInt8(flag.rawValue >> 8), 0x2C, 0x01]
            bytes += Array(repeating: 0x01, count: width)
            let data = try TreadmillDataParser.parse(bytes)
            #expect(data.instantaneousSpeedCenti == 300, "flag \(flag.rawValue)")
            // One byte short is a parse error, not a trap.
            #expect(throws: FTMSParseError.self) { try TreadmillDataParser.parse(Array(bytes.dropLast())) }
            // One byte extra is a parse error too: the payload is kept, the sample dropped.
            #expect(throws: FTMSParseError.trailingBytes(1)) { try TreadmillDataParser.parse(bytes + [0]) }
        }
    }

    @Test func missingBitConsumesNothing() throws {
        // Speed, then elapsed time directly: nothing between them.
        let data = try TreadmillDataParser.parse([0x00, 0x04, 0x2C, 0x01, 0x10, 0x00])
        #expect(data.instantaneousSpeedCenti == 300)
        #expect(data.elapsedTimeS == 16)
        #expect(data.totalDistanceM == nil)
    }

    @Test func distanceIsLittleEndian24Bit() throws {
        let data = try TreadmillDataParser.parse([0x04, 0x00, 0x00, 0x00, 0x56, 0x34, 0x12])
        #expect(data.totalDistanceM == 0x123456)
        #expect(data.totalDistanceM! > 65_535)
    }

    @Test(arguments: [(Int16(25), 25), (-30, -30), (0, 0), (0x7FFF, nil), (Int16.min, -32_768)] as [(Int16, Int?)])
    func inclineSign(raw: Int16, expected: Int?) throws {
        var writer = ByteWriter()
        writer.u16(TreadmillDataFlags.inclination.rawValue)
        writer.u16(100)
        writer.s16(raw)
        writer.s16(0)
        let data = try TreadmillDataParser.parse(writer.bytes)
        #expect(data.inclinationFieldPresent)
        #expect(data.inclinationDeci == expected)
    }

    @Test func energySentinelsAreMissingAndZeroIsZero() throws {
        var fields = TreadmillFields()
        fields.speedCenti = 100
        fields.totalEnergyKcal = 0xFFFF
        fields.energyPerHourKcal = 0
        fields.energyPerMinuteKcal = 0xFF
        let data = try TreadmillDataParser.parse(TreadmillDataEncoder.encode(fields))
        #expect(data.totalEnergyKcal == nil)
        #expect(data.energyPerHourKcal == 0)
        #expect(data.energyPerMinuteKcal == nil)
    }

    @Test func shortBufferIsAnError() {
        #expect(throws: FTMSParseError.self) { try TreadmillDataParser.parse([0x8C]) }
        #expect(throws: FTMSParseError.self) { try TreadmillDataParser.parse([0x8C, 0x04, 0xC8, 0x00, 0xFE]) }
    }

    @Test(arguments: PaceWidth.allCases)
    func bothPaceWidthsKeepElapsedTime(width: PaceWidth) throws {
        var fields = TreadmillFields()
        fields.speedCenti = 300
        fields.distanceM = 42
        fields.instantaneousPace = 5
        fields.averagePace = 6
        fields.paceWidth = width
        fields.heartRateBPM = 95
        fields.elapsedS = 1234
        let data = try TreadmillDataParser.parse(TreadmillDataEncoder.encode(fields))
        #expect(data.paceWidth == width)
        #expect(data.elapsedTimeS == 1234)
        #expect(data.heartRateBPM == 95)
        #expect(data.totalDistanceM == 42)
        #expect(data.instantaneousPaceRaw == 5)
        #expect(data.averagePaceRaw == 6)
    }

    @Test func splitRecordsReassemble() throws {
        var assembler = TreadmillRecordAssembler(holdsRecords: true)
        var first = TreadmillFields()
        first.speedCenti = 250
        first.distanceM = 10
        first.elapsedS = 60
        var continuation = TreadmillFields()
        continuation.moreData = true
        continuation.totalEnergyKcal = 7
        continuation.elapsedS = 60
        let a = try TreadmillDataParser.parse(TreadmillDataEncoder.encode(first))
        let b = try TreadmillDataParser.parse(TreadmillDataEncoder.encode(continuation))
        #expect(assembler.accept(a, atMs: 0).isEmpty)
        #expect(assembler.accept(b, atMs: 40).isEmpty)
        let done = assembler.finish()
        #expect(done.count == 1)
        #expect(done[0].record.instantaneousSpeedCenti == 250)
        #expect(done[0].record.totalDistanceM == 10)
        #expect(done[0].record.totalEnergyKcal == 7)
        #expect(!done[0].record.flags.contains(.moreData))
    }

    @Test func strayContinuationIsDropped() throws {
        var continuation = TreadmillFields()
        continuation.moreData = true
        continuation.totalEnergyKcal = 7
        let b = try TreadmillDataParser.parse(TreadmillDataEncoder.encode(continuation))

        var holding = TreadmillRecordAssembler(holdsRecords: true)
        #expect(holding.accept(b, atMs: 0).isEmpty)
        #expect(holding.finish().isEmpty)

        var immediate = TreadmillRecordAssembler()
        #expect(immediate.accept(b, atMs: 0).isEmpty)
        #expect(!immediate.holdsRecords)
    }

    @Test func continuationWithOtherElapsedTimeIsDropped() throws {
        var assembler = TreadmillRecordAssembler(holdsRecords: true)
        var first = TreadmillFields()
        first.speedCenti = 250
        first.elapsedS = 60
        var continuation = TreadmillFields()
        continuation.moreData = true
        continuation.totalEnergyKcal = 7
        continuation.elapsedS = 61
        _ = assembler.accept(try TreadmillDataParser.parse(TreadmillDataEncoder.encode(first)), atMs: 0)
        let out = assembler.accept(try TreadmillDataParser.parse(TreadmillDataEncoder.encode(continuation)), atMs: 100)
        #expect(out.count == 1)
        #expect(out[0].record.instantaneousSpeedCenti == 250)
        #expect(out[0].record.totalEnergyKcal == nil)
    }

    @Test func splitScenarioTravelsThroughThePipeline() {
        let (pipeline, output) = Simulator.run(SimulatorScenario.splitRecord.events())
        #expect(pipeline.assembler.holdsRecords)
        #expect(output.parseError == nil)
        let summary = output.finished?.0
        #expect(summary != nil)
        #expect(summary?.energyKcal != nil)
    }

    @Test func paceScenarioLocksTheWidth() {
        let (pipeline, output) = Simulator.run(SimulatorScenario.paceWidths.events())
        #expect(pipeline.lockedPaceWidth == .oneByte)
        #expect(pipeline.parseErrorCount == 0)
        #expect(pipeline.lastRecord?.elapsedTimeS == 630)
        #expect(output.finished != nil)
    }
}
