import Foundation

/// What the widgets show, written by the app into the App Group container.
///
/// The widget never opens the SwiftData store. Without the App Group (the
/// unsigned Actions build), `containerURL` is `nil`, nothing is written, and
/// the widget shows its placeholder.
struct WidgetSnapshot: Codable, Equatable {
    struct Day: Codable, Equatable, Identifiable {
        var start: Date
        var metres: Int
        var id: Date { start }
    }

    var updatedAt: Date
    var unitSymbol: String
    var metresPerUnit: Double
    /// The last seven local days, oldest first, today last.
    var days: [Day]
    var dailyGoalM: Int?
    var walking: Bool

    static let placeholder = WidgetSnapshot(
        updatedAt: .now,
        unitSymbol: "km",
        metresPerUnit: 1000,
        days: (0..<7).map { offset in
            Day(start: Calendar.current.date(byAdding: .day, value: offset - 6, to: Calendar.current.startOfDay(for: .now))!, metres: [1800, 2400, 0, 3100, 2200, 2900, 1250][offset])
        },
        dailyGoalM: 3000,
        walking: false
    )

    /// Today's metres, or 0 when the snapshot was written on an earlier day.
    func todayMetres(now: Date = .now, calendar: Calendar = .current) -> Int {
        days.first { calendar.isDate($0.start, inSameDayAs: now) }?.metres ?? 0
    }

    /// Seven days ending today, filling days the app has not written yet.
    func week(now: Date = .now, calendar: Calendar = .current) -> [Day] {
        let today = calendar.startOfDay(for: now)
        return (0..<7).map { offset in
            let start = calendar.date(byAdding: .day, value: offset - 6, to: today)!
            return Day(start: start, metres: days.first { calendar.isDate($0.start, inSameDayAs: start) }?.metres ?? 0)
        }
    }

    func format(_ metres: Int) -> String {
        (Double(metres) / metresPerUnit).formatted(.number.precision(.fractionLength(2)))
    }
}

enum WidgetSnapshotStore {
    static let fileName = "widget-snapshot.json"

    /// `group.<app bundle id>`, from the `FTMSLedgerAppGroup` Info.plist key.
    static var appGroup: String? {
        Bundle.main.object(forInfoDictionaryKey: "FTMSLedgerAppGroup") as? String
    }

    static var url: URL? {
        guard let appGroup else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent(fileName)
    }

    static func load() -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    @discardableResult
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        guard let url, let data = try? JSONEncoder().encode(snapshot) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }
}
