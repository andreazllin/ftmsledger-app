import Testing
@testable import FTMSKit

struct InclineTests {
    @Test func flagNeverSetIsUnavailable() {
        var incline = InclineAccumulator()
        incline.observe(fieldPresent: false, reportedDeci: nil, movingDtMs: 1000, distanceMm: 800)
        #expect(incline.source == .unavailable)
        #expect(incline.averageDeci == nil)
    }

    @Test func sentinelIsLeftOutOfTheAverage() {
        var incline = InclineAccumulator()
        incline.observe(fieldPresent: true, reportedDeci: 20, movingDtMs: 0, distanceMm: 0)
        incline.observe(fieldPresent: true, reportedDeci: nil, movingDtMs: 1000, distanceMm: 800)
        incline.observe(fieldPresent: true, reportedDeci: 40, movingDtMs: 1000, distanceMm: 800)
        incline.observe(fieldPresent: true, reportedDeci: 40, movingDtMs: 1000, distanceMm: 800)
        // 2.0 % held for one interval, unknown for one, 4.0 % for one.
        #expect(incline.reported.weightMs == 2000)
        #expect(incline.averageDeci == 30)
    }

    @Test func constantZeroWithoutCommandsIsUnverified() {
        let (_, output) = Simulator.run(SimulatorScenario.steadyFlat.events())
        let summary = output.finished?.0
        #expect(summary?.inclineSource == .unverified)
        #expect(summary?.avgInclineDeci == 0)
        #expect(summary?.elevationGainMm == nil)
    }

    @Test func stuckZeroWithCommandsIsCommanded() throws {
        let (_, output) = Simulator.run(SimulatorScenario.inclineCommanded.events())
        let summary = try #require(output.finished?.0)
        #expect(summary.inclineSource == .commanded)
        // 0 % for 20 s, 4 % for 40 s, 8 % for 60 s.
        #expect(abs((summary.avgInclineDeci ?? 0) - (0 * 20 + 40 * 40 + 80 * 60) / 120) <= 1)
        #expect(summary.maxInclineDeci == 80)
        #expect((summary.elevationGainMm ?? 0) > 0)
    }

    @Test func rampIsReportedAndElevationFollowsTheMeasuredSeries() throws {
        let (_, output) = Simulator.run(SimulatorScenario.inclineRamp.events())
        let summary = try #require(output.finished?.0)
        #expect(summary.inclineSource == .reported)
        #expect(summary.maxInclineDeci == 50)
        #expect((summary.elevationGainMm ?? 0) > 0)
        #expect(summary.elevationLossMm == 0)
    }

    @Test func elevationIsTheVerticalComponent() {
        let grades = [0, 25, 50, 100, 150, 150, 80, -30, 0]
        let distances = [0, 800, 820, 760, 900, 830, 810, 790, 805]
        var incline = InclineAccumulator(incrementDeci: 5)
        var expectedGain = 0.0
        var expectedLoss = 0.0
        for index in grades.indices {
            if index > 0 {
                let grade = Double(grades[index - 1]) / 1000
                let rise = Double(distances[index]) * grade / (1 + grade * grade).squareRoot()
                if rise > 0 { expectedGain += rise } else { expectedLoss -= rise }
            }
            incline.observe(fieldPresent: true, reportedDeci: grades[index], movingDtMs: index == 0 ? 0 : 1000, distanceMm: distances[index])
        }
        #expect(incline.source == .reported)
        #expect(abs(Double(incline.elevationGainMm ?? 0) - expectedGain) <= 1)
        #expect(abs(Double(incline.elevationLossMm ?? 0) - expectedLoss) <= 1)
        #expect(abs(InclineMath.verticalFactor(deci: 150) - 0.1483) < 0.0005)
    }

    @Test func movementBelowTheIncrementIsNotReported() {
        var incline = InclineAccumulator(incrementDeci: 10)
        incline.observe(fieldPresent: true, reportedDeci: 0, movingDtMs: 0, distanceMm: 0)
        incline.observe(fieldPresent: true, reportedDeci: 5, movingDtMs: 1000, distanceMm: 800)
        #expect(incline.source == .unverified)
        incline.observe(fieldPresent: true, reportedDeci: 10, movingDtMs: 1000, distanceMm: 800)
        #expect(incline.source == .reported)
    }

    @Test func inclineChangedWhileStoppedAddsNoElevation() {
        var incline = InclineAccumulator()
        incline.observe(fieldPresent: true, reportedDeci: 0, movingDtMs: 0, distanceMm: 0)
        incline.observe(fieldPresent: true, reportedDeci: 100, movingDtMs: 0, distanceMm: 0)
        incline.observe(fieldPresent: true, reportedDeci: 100, movingDtMs: 0, distanceMm: 0)
        #expect(incline.source == .reported)
        #expect(incline.elevationGainMm == 0)
    }
}
