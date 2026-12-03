import Foundation
import Testing
@testable import FTMSKit

struct Y5CaptureTests {
    static let fixtureURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/y5-2026-12-03.txt")

    /// Phone time in milliseconds and the payload, one per non-comment line.
    static func fixture() throws -> [(ms: Int, bytes: [UInt8])] {
        let text = try String(contentsOf: fixtureURL, encoding: .utf8)
        return try text.split(separator: "\n").compactMap { line -> (Int, [UInt8])? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
            let parts = trimmed.split(separator: " ", maxSplits: 1)
            let clock = parts[0].split(separator: ":")
            let seconds = clock[2].split(separator: ".")
            let ms = (Int(clock[0])! * 3600 + Int(clock[1])! * 60 + Int(seconds[0])!) * 1000 + Int(seconds[1])!
            return (ms, try #require(Hex.bytes(String(parts[1]))))
        }
    }

    @Test func fixtureMatchesTheCompiledCapture() throws {
        let lines = try Self.fixture()
        #expect(lines.count == 81)
        let start = lines[0].ms
        let compiled = Y5Capture.payloads
        #expect(compiled.count == lines.count)
        for (line, payload) in zip(lines, compiled) {
            #expect(line.ms - start == payload.offsetMs)
            #expect(line.bytes == payload.bytes)
        }
    }

    @Test func everyPayloadParsesWithTheSameFlags() throws {
        var distances: [Int] = []
        for line in try Self.fixture() {
            let data = try TreadmillDataParser.parse(line.bytes)
            #expect(data.flags.rawValue == 0x048C)
            #expect(data.inclinationDeci == 0)
            #expect(data.remainingTimeS == nil)
            distances.append(data.totalDistanceM ?? -1)
        }
        #expect(distances.first == 1790)
        #expect(distances.last == 1850)
        let steps = zip(distances, distances.dropFirst()).map { $1 - $0 }.filter { $0 != 0 }
        #expect(steps.allSatisfy { $0 == 10 })
    }

    @Test func replayYieldsTheSessionDeltaNotThePadCounters() throws {
        let (pipeline, output) = Simulator.run(SimulatorScenario.y5Capture.events())
        #expect(pipeline.parseErrorCount == 0)
        let (summary, _) = try #require(output.finished)
        #expect(summary.distanceM == 60)
        #expect(summary.distanceSource == .device)
        #expect(summary.energyKcal == 5)
        #expect(abs(summary.elapsedTimeMs - 78_000) <= 1000)
        #expect(abs(summary.movingTimeMs - 78_000) <= 1000)
        #expect(abs(summary.avgSpeedTimeWeightedCenti - 245) <= 5)
        #expect(abs(summary.avgSpeedFromDistanceCenti - 277) <= 5)
        #expect(summary.inclineSource == .unverified)
        #expect(summary.avgInclineDeci == 0)
        #expect(summary.elevationGainMm == nil)
        #expect(summary.elevationLossMm == nil)
        #expect(summary.deviceDistanceAtStartM == 1790)
        #expect(summary.deviceEnergyAtStartKcal == 143)
        #expect(summary.deviceElapsedAtStartS == 2326)
        #expect(summary.energyRatesEverNonZero == false)
        #expect(summary.remainingTimeS == nil)
        #expect(summary.maxSpeedCenti == 310)
    }

    @Test func speedRampIsNotCollapsedInStoredSamples() throws {
        let (_, output) = Simulator.run(SimulatorScenario.y5Capture.events())
        let speeds = Set(output.samples.compactMap(\.speedCenti))
        #expect(speeds.isSuperset(of: [200, 210, 220, 270, 300, 310]))
        #expect(output.samples.count <= 81)
        #expect(output.samples.count >= 70)
    }
}
