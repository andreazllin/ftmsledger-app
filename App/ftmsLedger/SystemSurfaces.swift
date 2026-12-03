import ActivityKit
import Foundation
import FTMSKit
import SwiftData
import WidgetKit

/// Starts, updates, and ends the walk's Live Activity from the foreground.
@MainActor
final class WalkActivityController {
    private var activity: Activity<WalkActivityAttributes>?
    private var lastUpdate = Date.distantPast
    private var lastState: WalkActivityAttributes.ContentState?

    /// The Island and the Lock Screen go stale this long after the last sample.
    static let staleAfter: TimeInterval = 15

    func start(padName: String, unit: DistanceUnit, state: WalkActivityAttributes.ContentState) {
        guard activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = WalkActivityAttributes(
            padName: padName,
            unitSymbol: unit.symbol,
            metresPerUnit: unit == .kilometres ? 1000 : Fmt.metresPerMile,
            speedSymbol: unit.speedSymbol,
            speedFactor: unit == .kilometres ? 1 : 1000 / Fmt.metresPerMile
        )
        activity = try? Activity.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: .now.addingTimeInterval(Self.staleAfter)),
            pushType: nil
        )
        lastState = state
        lastUpdate = .now
    }

    func update(_ state: WalkActivityAttributes.ContentState) {
        guard let activity, state != lastState, Date.now.timeIntervalSince(lastUpdate) >= 2 || state.paused != lastState?.paused else { return }
        lastState = state
        lastUpdate = .now
        let content = ActivityContent(state: state, staleDate: .now.addingTimeInterval(Self.staleAfter))
        // `Activity` is not Sendable; ActivityKit serialises updates itself.
        nonisolated(unsafe) let handle = activity
        Task { await handle.update(content) }
    }

    func end(_ state: WalkActivityAttributes.ContentState?) {
        guard let activity else { return }
        self.activity = nil
        lastState = nil
        let content = state.map { ActivityContent(state: $0, staleDate: nil) }
        nonisolated(unsafe) let handle = activity
        Task { await handle.end(content, dismissalPolicy: .default) }
    }
}

/// Writes the widget snapshot and asks WidgetKit to reload, at most every 30 s
/// during a walk and immediately when a walk ends or the totals change.
@MainActor
enum WidgetPublisher {
    private static var lastPublish = Date.distantPast

    static func publish(_ context: ModelContext, walking: Bool, force: Bool = false) {
        guard force || Date.now.timeIntervalSince(lastPublish) >= 30 else { return }
        lastPublish = .now
        let settings = WalkStore.settings(in: context)
        let kept = WalkStore.kept(WalkStore.sessions(in: context), includePractice: settings.includePracticeWalks)
        let calendar = WalkStore.calendar
        let today = calendar.startOfDay(for: .now)
        let days = (0..<7).map { offset -> WidgetSnapshot.Day in
            let start = calendar.date(byAdding: .day, value: offset - 6, to: today)!
            let metres = kept.filter { calendar.isDate($0.startedAt, inSameDayAs: start) }.reduce(0) { $0 + $1.distanceM }
            return WidgetSnapshot.Day(start: start, metres: metres)
        }
        let snapshot = WidgetSnapshot(
            updatedAt: .now,
            unitSymbol: settings.unit.symbol,
            metresPerUnit: settings.unit == .kilometres ? 1000 : Fmt.metresPerMile,
            days: days,
            dailyGoalM: settings.dailyGoalM,
            walking: walking
        )
        if WidgetSnapshotStore.save(snapshot) {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
