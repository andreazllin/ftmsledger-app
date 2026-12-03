import AppIntents
import Foundation
import SwiftData

/// "How far did I walk today?" for Siri and Shortcuts. Reads SwiftData on the
/// device; practice walks stay out unless Settings includes them.
struct TodayDistanceIntent: AppIntent {
    static let title: LocalizedStringResource = "How far did I walk today?"
    static let description = IntentDescription("Says today's walking pad distance from ftmsLedger.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Double> {
        let context = AppLaunch.container.mainContext
        let settings = WalkStore.settings(in: context)
        let totals = WalkStore.totals(WalkStore.sessions(in: context), includePractice: settings.includePracticeWalks)
        let spoken = Fmt.spokenDistance(totals.todayM, settings.unit)
        return .result(value: Fmt.distanceValue(totals.todayM, settings.unit), dialog: "\(spoken) today")
    }
}

struct FTMSLedgerShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TodayDistanceIntent(),
            phrases: [
                "How far did I walk today in \(.applicationName)",
                "\(.applicationName) distance today",
            ],
            shortTitle: "Today's Distance",
            systemImageName: "figure.walk"
        )
    }
}
