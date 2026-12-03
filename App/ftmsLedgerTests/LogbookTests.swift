import Foundation
import FTMSKit
import SwiftData
import Testing
@testable import ftmsLedger

@MainActor
struct LogbookTests {
    let container: ModelContainer
    var context: ModelContext { container.mainContext }

    init() throws {
        container = try AppLaunch.makeMemoryContainer()
    }

    private func walk(_ metres: Int, notes: String = "", incline: InclineSource = .unverified) -> WalkSession {
        let session = WalkSession(source: .ble, startedAt: Date(timeIntervalSince1970: 1_796_000_000))
        session.status = .completed
        session.endedAt = session.startedAt.addingTimeInterval(1800)
        session.distanceM = metres
        session.movingTimeMs = 1_700_000
        session.elapsedTimeMs = 1_800_000
        session.avgSpeedTimeWeightedCenti = 312
        session.avgSpeedFromDistanceCenti = 318
        session.maxSpeedCenti = 350
        session.inclineSourceRaw = incline.rawValue
        session.avgInclineDeci = incline == .unavailable ? nil : 0
        session.energyKcal = incline == .unavailable ? nil : 87
        session.notes = notes
        context.insert(session)
        return session
    }

    @Test func csvRoundTripKeepsEveryMetreAndEmptyCells() throws {
        let original = walk(1501, notes: "after lunch, \"slow\"", incline: .unavailable)
        let csv = Exchange.csv([original])
        #expect(csv.hasPrefix(ExportedWalk.csvHeader + "\n"))
        #expect(csv.contains(",1.501,"))
        // Incline, elevation, and energy are empty, not zero.
        #expect(csv.contains(",,,unavailable,,,"))
        let parsed = Exchange.parseCSV(csv)
        #expect(parsed.count == 1)
        #expect(parsed[0].distanceM == 1501)
        #expect(parsed[0].notes == "after lunch, \"slow\"")
        #expect(parsed[0].energy_kcal == nil)

        let other = try AppLaunch.makeMemoryContainer()
        #expect(Exchange.importWalks(parsed, replacingExisting: false, into: other.mainContext) == 1)
        let restored = try #require(WalkStore.sessions(in: other.mainContext).first)
        #expect(restored.id == original.id)
        #expect(restored.distanceM == 1501)
        #expect(restored.startedAt == original.startedAt)
        #expect(restored.avgInclineDeci == nil)
    }

    @Test func jsonOfOneWalkCarriesSamples() throws {
        let session = walk(60)
        let (_, output) = Simulator.run(SimulatorScenario.y5Capture.events())
        WalkStore.append(output.samples, to: session, in: context)
        try context.save()
        let walks = Exchange.parseJSON(Exchange.json([session]))
        #expect(walks.count == 1)
        #expect(walks[0].samples?.count == output.samples.count)
        #expect(walks[0].distance_km == "0.060")
        let all = Exchange.parseJSON(Exchange.json([session, walk(10)]))
        #expect(all.allSatisfy { $0.samples == nil })
    }

    @Test func importRefusesToReplaceUnlessConfirmed() throws {
        let session = walk(1000)
        try context.save()
        var exported = Exchange.parseJSON(Exchange.json([session]))
        exported[0].distance_km = "2.000"
        #expect(Exchange.conflicts(exported, in: context).count == 1)
        #expect(Exchange.importWalks(exported, replacingExisting: false, into: context) == 0)
        #expect(WalkStore.sessions(in: context).first?.distanceM == 1000)
        #expect(Exchange.importWalks(exported, replacingExisting: true, into: context) == 1)
        #expect(WalkStore.sessions(in: context).count == 1)
        #expect(WalkStore.sessions(in: context).first?.distanceM == 2000)
    }

    @Test func discardedWalksLeaveTotalsAndCanBeRestored() throws {
        let session = walk(1200)
        session.startedAt = .now
        try context.save()
        #expect(WalkStore.totals(WalkStore.sessions(in: context), includePractice: false).todayM == 1200)
        session.discard()
        #expect(session.discardedAt != nil)
        #expect(WalkStore.totals(WalkStore.sessions(in: context), includePractice: false).todayM == 0)
        session.restore()
        #expect(WalkStore.totals(WalkStore.sessions(in: context), includePractice: false).todayM == 1200)
    }

    @Test func pauseIntervalsRoundTrip() {
        let session = walk(500)
        let first = DateInterval(start: Date(timeIntervalSince1970: 1_796_000_100), end: Date(timeIntervalSince1970: 1_796_000_160))
        session.pauseIntervals = [first]
        session.pauseIntervals.append(DateInterval(start: Date(timeIntervalSince1970: 1_796_000_500), duration: 30))
        #expect(session.pauseIntervals.count == 2)
        #expect(session.pauseIntervals[0] == first)
    }

    @Test func widgetSnapshotRollsOverToAnEmptyDay() {
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now))!
        let snapshot = WidgetSnapshot(
            updatedAt: yesterday,
            unitSymbol: "km",
            metresPerUnit: 1000,
            days: [WidgetSnapshot.Day(start: yesterday, metres: 2500)],
            dailyGoalM: nil,
            walking: false
        )
        #expect(snapshot.todayMetres() == 0)
        let week = snapshot.week()
        #expect(week.count == 7)
        #expect(week[5].metres == 2500)
        #expect(week[6].metres == 0)
    }
}
