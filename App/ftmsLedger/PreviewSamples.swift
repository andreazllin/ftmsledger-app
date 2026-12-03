import Foundation
import FTMSKit
import SwiftData

/// In-memory data for the canvas, so previews never need a pad.
@MainActor
enum PreviewSamples {
    static let container: ModelContainer = {
        let container = try! AppLaunch.makeMemoryContainer()
        let context = container.mainContext
        let settings = AppSettings()
        settings.didFinishOnboarding = true
        context.insert(settings)
        let pad = Pad(platformIdentifier: UUID(), name: "HomeFitnessCode Y5")
        pad.modelNumber = "Y5"
        pad.firmwareRevision = "1.0.3"
        pad.inclineFieldObserved = true
        context.insert(pad)
        for (daysAgo, metres, incline) in [(0, 1250, InclineSource.unverified), (1, 3420, .reported), (3, 2100, .unavailable), (9, 4800, .commanded), (35, 2600, .unverified)] {
            let start = Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now)!.addingTimeInterval(-3600)
            let session = WalkSession(source: .ble, startedAt: start, pad: pad)
            session.status = .completed
            session.distanceM = metres
            session.movingTimeMs = metres * 1200
            session.elapsedTimeMs = metres * 1300
            session.endedAt = start.addingTimeInterval(Double(session.elapsedTimeMs) / 1000)
            session.maxSpeedCenti = 340
            session.avgSpeedTimeWeightedCenti = 290
            session.avgSpeedFromDistanceCenti = metres * 360_000 / session.movingTimeMs
            session.inclineSourceRaw = incline.rawValue
            session.avgInclineDeci = incline == .unavailable ? nil : (incline == .unverified ? 0 : 35)
            session.maxInclineDeci = session.avgInclineDeci.map { $0 + 15 }
            session.elevationGainMm = incline == .reported || incline == .commanded ? metres * 34 : nil
            session.energyKcal = metres / 20
            session.deviceDistanceAtStartM = 1790
            session.deviceEnergyAtStartKcal = 143
            session.deviceElapsedAtStartS = 2326
            session.notes = daysAgo == 1 ? "Before the call" : ""
            context.insert(session)
        }
        try? context.save()
        return container
    }()

    static let emptyContainer: ModelContainer = {
        let container = try! AppLaunch.makeMemoryContainer()
        let settings = AppSettings()
        settings.didFinishOnboarding = true
        container.mainContext.insert(settings)
        return container
    }()

    static var session: WalkSession {
        let sessions = (try? container.mainContext.fetch(FetchDescriptor<WalkSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))) ?? []
        return sessions[1]
    }
}
