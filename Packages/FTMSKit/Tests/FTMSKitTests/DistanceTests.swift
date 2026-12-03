import Testing
@testable import FTMSKit

struct DistanceTests {
    @Test func remainderCarriesOverAnHour() {
        var accumulator = DistanceAccumulator(speedCenti: 100)
        for _ in 0..<3600 {
            accumulator.add(deviceM: nil, speedCenti: 100, dtMs: 1000, gapMs: 1000)
        }
        #expect(abs(accumulator.metres - 1000) <= 1)
        #expect(accumulator.source == .integrated)
    }

    @Test func steadyCounterAtOneKilometrePerHour() {
        // 1.00 km/h is 0.278 m/s: 16 or 17 m in 60 s.
        var counted = DistanceAccumulator()
        var frozen = DistanceAccumulator()
        for second in 0...60 {
            counted.add(deviceM: second * 100 / 360, speedCenti: 100, dtMs: second == 0 ? 0 : 1000, gapMs: 1000)
            frozen.add(deviceM: 5, speedCenti: 100, dtMs: second == 0 ? 0 : 1000, gapMs: 1000)
        }
        counted.settle()
        frozen.settle()
        #expect((16...17).contains(counted.metres))
        #expect(counted.source == .device)
        #expect((16...17).contains(frozen.metres))
        #expect(frozen.source == .integrated)
    }

    @Test func counterFrozenWhileStoppedAddsNothing() {
        var accumulator = DistanceAccumulator()
        for second in 0...30 { accumulator.add(deviceM: second, speedCenti: 360, dtMs: 1000, gapMs: 1000) }
        // The interval that ends at the first stopped sample was still walked.
        accumulator.add(deviceM: 30, speedCenti: 0, dtMs: 1000, gapMs: 1000)
        let walked = accumulator.metres
        for _ in 0..<30 { accumulator.add(deviceM: 30, speedCenti: 0, dtMs: 1000, gapMs: 1000) }
        #expect(accumulator.metres == walked)
        for second in 31...40 { accumulator.add(deviceM: second, speedCenti: 360, dtMs: 1000, gapMs: 1000) }
        accumulator.settle()
        #expect(accumulator.metres == 40)
        #expect(accumulator.source == .device)
    }

    @Test func resetToZeroBetweenBoutsSumsBoth() {
        let (_, output) = Simulator.run(SimulatorScenario.counterReset.events())
        let summary = output.finished?.0
        #expect(summary?.distanceM == 100)
        #expect(output.events.filter { if case .opened = $0 { true } else { false } }.count == 1)
    }

    @Test func resetOnReconnectKeepsEarlierMetres() {
        let (_, output) = Simulator.run(SimulatorScenario.reconnectGap.events())
        let summary = output.finished?.0
        // 25 m before the drop, 25 m after the counter restarts at 0.
        #expect(summary?.distanceM == 50)
    }

    @Test func frozenCounterIntegratesThenAMismatchedCatchUpIsMixed() {
        let (_, output) = Simulator.run(SimulatorScenario.frozenThenCatchUp.events())
        let summary = output.finished?.0
        // 30 s frozen at 3 km/h integrates 25 m; the pad then jumps 23 m. Within
        // 20 %, so the pad's delta replaces the integrated stretch.
        #expect(summary?.distanceSource == .device)
        #expect(summary.map { (70...80).contains($0.distanceM) } == true)

        var accumulator = DistanceAccumulator(baselineM: 400, speedCenti: 300)
        for _ in 0..<30 { accumulator.add(deviceM: 400, speedCenti: 300, dtMs: 1000, gapMs: 1000) }
        #expect(accumulator.metres == 25)
        accumulator.add(deviceM: 405, speedCenti: 300, dtMs: 1000, gapMs: 1000)
        // A 5 m jump after 25 m walked: keep the integrated metres.
        #expect(accumulator.source == .mixed)
        #expect(accumulator.metres == 25)
    }

    @Test func singleTwoKilometreJumpIsIgnored() {
        var accumulator = DistanceAccumulator(baselineM: 100)
        accumulator.add(deviceM: 101, speedCenti: 300, dtMs: 1000, gapMs: 1000)
        accumulator.add(deviceM: 2101, speedCenti: 300, dtMs: 1000, gapMs: 1000)
        accumulator.add(deviceM: 2102, speedCenti: 300, dtMs: 1000, gapMs: 1000)
        accumulator.settle()
        #expect(accumulator.metres < 10)
    }

    @Test func midWalkConnectionIsABaseline() {
        var accumulator = DistanceAccumulator()
        accumulator.add(deviceM: 800, speedCenti: 300, dtMs: 0, gapMs: 0)
        #expect(accumulator.metres == 0)
        accumulator.add(deviceM: 801, speedCenti: 300, dtMs: 1000, gapMs: 1000)
        #expect(accumulator.metres == 1)
    }

    @Test func tenMetreQuantumStaysDevice() {
        // A 10 m counter at 2 km/h holds each value for about 18 s.
        var accumulator = DistanceAccumulator(baselineM: 1790, speedCenti: 200)
        var internalMm = 1_795_000
        for _ in 0..<180 {
            internalMm += 200 * 1000 / 360
            accumulator.add(deviceM: internalMm / 10_000 * 10, speedCenti: 200, dtMs: 1000, gapMs: 1000)
        }
        accumulator.settle()
        #expect(accumulator.source == .device)
        #expect(accumulator.metres == 100)
    }

    @Test func oneHourAtThreeKilometresPerHour() {
        let (_, output) = Simulator.run(Simulator.walk(seconds: 3600, quantumM: 10, incline: { _ in 0 }))
        let summary = output.finished?.0
        #expect(summary.map { abs($0.distanceM - 3000) <= 1 } == true)
    }

    @Test func distanceOmittedForcesIntegration() {
        let (_, output) = Simulator.run(SimulatorScenario.distanceOmitted.events())
        let summary = output.finished?.0
        #expect(summary?.distanceSource == .integrated)
        #expect(summary?.distanceM == 50)
        #expect(summary?.inclineSource == .unavailable)
    }

    @Test func energyUsesTheSameDeltaRule() {
        var energy = CounterDelta(maxStep: 50)
        energy.observe(143)
        energy.observe(144)
        energy.observe(146)
        energy.observe(2) // reset
        energy.observe(3)
        #expect(energy.total == 3 + 2 + 1)
    }
}
