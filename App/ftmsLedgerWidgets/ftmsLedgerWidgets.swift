import ActivityKit
import Charts
import SwiftUI
import WidgetKit

@main
struct ftmsLedgerWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        WalkLiveActivity()
    }
}

// MARK: - Today and the week

struct SnapshotEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
    var isPlaceholder: Bool
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .placeholder, isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(entry(at: .now, preview: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        // The app reloads timelines when a walk changes the totals. The midnight
        // entry rolls today over to zero without the app running.
        let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400))
        completion(Timeline(entries: [entry(at: .now, preview: false), entry(at: midnight, preview: false)], policy: .after(midnight)))
    }

    private func entry(at date: Date, preview: Bool) -> SnapshotEntry {
        if let stored = WidgetSnapshotStore.load() {
            return SnapshotEntry(date: date, snapshot: stored, isPlaceholder: false)
        }
        return SnapshotEntry(date: date, snapshot: .placeholder, isPlaceholder: !preview)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "it.andrealin.ftmsledger.today", provider: SnapshotProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "ftmsledger://walk"))
        }
        .configurationDisplayName("Today's Walk")
        .description("Kilometres walked today, and the last seven days.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct TodayWidgetView: View {
    var entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var snapshot: WidgetSnapshot { entry.snapshot }
    private var today: Int { snapshot.todayMetres(now: entry.date) }

    var body: some View {
        switch family {
        case .accessoryInline:
            Label("\(snapshot.format(today)) \(snapshot.unitSymbol) today", systemImage: "figure.walk")
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Label("Today", systemImage: "figure.walk")
                    .font(.headline)
                Text("\(snapshot.format(today)) \(snapshot.unitSymbol)")
                    .font(.title3.bold())
                    .monospacedDigit()
                if let goal = snapshot.dailyGoalM {
                    ProgressView(value: min(Double(today), Double(goal)), total: Double(max(goal, 1)))
                }
            }
            .accessibilityElement(children: .combine)
        case .systemMedium:
            HStack(alignment: .top, spacing: 16) {
                hero
                Chart(snapshot.week(now: entry.date)) { day in
                    BarMark(
                        x: .value("Day", day.start, unit: .day),
                        y: .value("Distance", Double(day.metres) / snapshot.metresPerUnit)
                    )
                    .foregroundStyle(Calendar.current.isDate(day.start, inSameDayAs: entry.date) ? Color.accentColor : Color.secondary)
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.narrow))
                    }
                }
                .chartYAxis(.hidden)
                .accessibilityLabel("Last seven days")
            }
        default:
            hero
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Today", systemImage: snapshot.walking ? "figure.walk.motion" : "figure.walk")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(snapshot.format(today))
                .font(.system(.largeTitle, design: .rounded).bold())
                .monospacedDigit()
                .minimumScaleFactor(0.5)
            Text(snapshot.unitSymbol)
                .font(.headline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let goal = snapshot.dailyGoalM {
                ProgressView(value: min(Double(today), Double(goal)), total: Double(max(goal, 1)))
                    .accessibilityLabel("Daily goal")
            }
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }
}

// MARK: - Live Activity

struct WalkLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WalkActivityAttributes.self) { context in
            LockScreenWalkView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .padding()
                .widgetURL(URL(string: "ftmsledger://walk"))
        } dynamicIsland: { context in
            let attributes = context.attributes
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(attributes.distance(state)) \(attributes.unitSymbol)", systemImage: "figure.walk")
                        .font(.headline)
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(attributes.speed(state))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Label(attributes.movingTime(state), systemImage: "clock")
                        Spacer()
                        if let incline = attributes.incline(state) {
                            Label(incline, systemImage: "mountain.2.fill")
                        }
                        if context.isStale {
                            Text("Not updating")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .monospacedDigit()
                }
            } compactLeading: {
                Image(systemName: "figure.walk")
            } compactTrailing: {
                Text(attributes.distance(state))
                    .monospacedDigit()
            } minimal: {
                Image(systemName: "figure.walk")
            }
            .widgetURL(URL(string: "ftmsledger://walk"))
        }
    }
}

struct LockScreenWalkView: View {
    var attributes: WalkActivityAttributes
    var state: WalkActivityAttributes.ContentState
    var isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(state.paused ? "Walk paused" : "Walking", systemImage: "figure.walk")
                    .font(.subheadline)
                Spacer()
                if isStale {
                    Text("Not updating. Open ftmsLedger.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(attributes.distance(state))
                    .font(.system(.largeTitle, design: .rounded).bold())
                Text(attributes.unitSymbol)
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing) {
                    Text(attributes.speed(state))
                    Label(attributes.movingTime(state), systemImage: "clock")
                    if let incline = attributes.incline(state) {
                        Label(incline, systemImage: "mountain.2.fill")
                    }
                }
                .font(.subheadline)
            }
            .monospacedDigit()
        }
    }
}
