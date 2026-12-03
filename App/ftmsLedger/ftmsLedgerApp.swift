import FTMSKit
import SwiftData
import SwiftUI

@main
struct ftmsLedgerApp: App {
    @State private var model = WalkModel(transport: AppLaunch.makeTransport(), replaySpeed: AppLaunch.replaySpeed)

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .modelContainer(AppLaunch.container)
        }
    }
}

/// Container creation and launch arguments.
///
/// `-ui-testing` keeps the store in memory. `-replay` swaps the CoreBluetooth
/// central for the captured Y5 replay, and `-replay-speed N` runs it N times faster.
@MainActor
enum AppLaunch {
    static let arguments = ProcessInfo.processInfo.arguments
    static var isUITesting: Bool { arguments.contains("-ui-testing") }
    static var usesReplay: Bool { arguments.contains("-replay") }

    static var replaySpeed: Double {
        guard let index = arguments.firstIndex(of: "-replay-speed"), index + 1 < arguments.count else { return 1 }
        return Double(arguments[index + 1]) ?? 1
    }

    /// Set when the store could not be opened. The file is left in place.
    private(set) static var launchProblem: String?

    static let container: ModelContainer = {
        do {
            return try makeContainer(inMemory: isUITesting)
        } catch {
            launchProblem = "ftmsLedger could not open its walk history, so this session is not being saved. The history file was left untouched."
            return try! makeMemoryContainer()
        }
    }()

    static func makeContainer(inMemory: Bool) throws -> ModelContainer {
        let schema = Schema(versionedSchema: FTMSLedgerSchemaV1.self)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: schema, migrationPlan: FTMSLedgerMigrationPlan.self, configurations: configuration)
    }

    static func makeMemoryContainer() throws -> ModelContainer {
        try makeContainer(inMemory: true)
    }

    static func makeTransport() -> PadTransport {
        usesReplay ? ReplayPadTransport(scenario: .y5Capture, speed: replaySpeed) : PadCentral()
    }
}
