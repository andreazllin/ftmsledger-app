import Foundation
import FTMSKit
import SwiftData
import Testing
@testable import ftmsLedger

@MainActor
struct StoreTests {
    /// Held for the whole test: a context outlives nothing once its container is released.
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try AppLaunch.makeMemoryContainer()
    }

    private func session(_ metres: Int, source: WalkSource = .ble, startedAt: Date = .now, in context: ModelContext) -> WalkSession {
        let session = WalkSession(source: source, startedAt: startedAt)
        session.distanceM = metres
        session.status = .completed
        context.insert(session)
        return session
    }

    @Test func schemaVersionOneOpens() throws {
        let settings = WalkStore.settings(in: context)
        #expect(settings.unit == .kilometres)
        #expect(settings.didFinishOnboarding == false)
        #expect(settings.controlEnabled == false)
        #expect(FTMSLedgerSchemaV1.models.count == 4)
    }

    @Test func todayTotalCountsKeptWalksAndTheActiveOne() throws {
        _ = session(1250, in: context)
        let active = session(300, in: context)
        active.status = .active
        let discarded = session(10, in: context)
        discarded.status = .discarded
        _ = session(5000, startedAt: .now.addingTimeInterval(-400 * 86_400), in: context)
        try context.save()
        let totals = WalkStore.totals(WalkStore.sessions(in: context), includePractice: false)
        #expect(totals.todayM == 1550)
        #expect(totals.allTimeM == 6550)
    }

    @Test func practiceWalksStayOutUnlessIncluded() throws {
        _ = session(1000, in: context)
        _ = session(60, source: .simulator, in: context)
        try context.save()
        let sessions = WalkStore.sessions(in: context)
        #expect(WalkStore.totals(sessions, includePractice: false).allTimeM == 1000)
        #expect(WalkStore.totals(sessions, includePractice: true).allTimeM == 1060)
    }

    @Test func deletingASessionCascadesToSamples() throws {
        let walk = session(60, in: context)
        let (_, output) = Simulator.run(SimulatorScenario.y5Capture.events())
        WalkStore.append(output.samples, to: walk, in: context)
        try context.save()
        #expect(try context.fetchCount(FetchDescriptor<WalkSample>()) == output.samples.count)
        WalkStore.delete(walk, in: context)
        #expect(try context.fetchCount(FetchDescriptor<WalkSample>()) == 0)
    }

    @Test func replaySummaryIsStoredAsTheDelta() throws {
        let (_, output) = Simulator.run(SimulatorScenario.y5Capture.events())
        let (summary, _) = try #require(output.finished)
        let walk = WalkSession(source: .simulator, startedAt: .now)
        context.insert(walk)
        WalkStore.apply(summary, to: walk)
        #expect(walk.status == .completed)
        #expect(walk.distanceM == 60)
        #expect(walk.energyKcal == 5)
        #expect(walk.inclineSource == .unverified)
        #expect(walk.avgInclineDeci == 0)
        #expect(walk.elevationGainMm == nil)
        #expect(walk.deviceDistanceAtStartM == 1790)
    }

    @Test func rememberingAPadForgetsTheOthers() throws {
        let first = WalkStore.remember(platformIdentifier: UUID(), name: "Y5", in: context)
        let second = WalkStore.remember(platformIdentifier: UUID(), name: "Other", in: context)
        #expect(!first.isRemembered)
        #expect(second.isRemembered)
        #expect(WalkStore.rememberedPad(in: context)?.name == "Other")
        WalkStore.forgetPads(in: context)
        #expect(WalkStore.rememberedPad(in: context) == nil)
    }

    @Test func formattingKeepsTwoDecimals() {
        // Display follows the device locale (0,06 km in Italy); compare without the separator.
        func plain(_ text: String) -> String { text.replacingOccurrences(of: ",", with: ".") }
        #expect(plain(Fmt.distance(60, .kilometres)) == "0.06 km")
        #expect(plain(Fmt.distance(1850, .kilometres)) == "1.85 km")
        #expect(Fmt.duration(2_326_000) == "38:46")
        #expect(Fmt.duration(3_723_000) == "1:02:03")
        #expect(plain(Fmt.incline(0)) == "0.0 %")
    }
}
