import Charts
import FTMSKit
import SwiftData
import SwiftUI

/// Trailing windows, as LocalScale's chart ranges: not calendar weeks.
enum ChartRange: String, CaseIterable, Identifiable {
    case week = "Week"
    case month = "Month"
    case year = "Year"
    case all = "All"

    var id: String { rawValue }

    var days: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .year: 365
        case .all: nil
        }
    }

    /// Bars per day for short ranges, per month for long ones.
    var bucket: Calendar.Component { self == .week || self == .month ? .day : .month }
}

struct ChartPoint: Identifiable, Equatable {
    var date: Date
    var metres: Int
    var cumulativeMetres: Int
    var id: Date { date }
}

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WalkSession.startedAt, order: .reverse) private var sessions: [WalkSession]
    @Query private var settings: [AppSettings]
    @State private var range: ChartRange = .week
    @State private var search = ""
    @State private var pendingDelete: WalkSession?
    @State private var editing: WalkSession?
    @State private var editText = ""
    @State private var noting: WalkSession?
    @State private var noteText = ""

    private var unit: DistanceUnit { settings.first?.unit ?? .kilometres }

    private var kept: [WalkSession] {
        WalkStore.kept(sessions, includePractice: settings.first?.includePracticeWalks ?? false)
    }

    private var visible: [WalkSession] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return kept }
        return kept.filter { $0.notes.localizedCaseInsensitiveContains(query) }
    }

    private var months: [(month: Date, sessions: [WalkSession])] {
        let calendar = WalkStore.calendar
        let grouped = Dictionary(grouping: visible) { calendar.dateInterval(of: .month, for: $0.startedAt)?.start ?? $0.startedAt }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if kept.isEmpty {
                    ContentUnavailableView("No walks yet", systemImage: "figure.walk", description: Text("Walks appear here once the pad has moved and stopped."))
                } else {
                    list
                }
            }
            .navigationTitle("History")
        }
        .confirmationDialog(
            "Delete this walk?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Walk", role: .destructive) {
                pendingDelete?.discard()
                try? context.save()
                WidgetPublisher.publish(context, walking: false, force: true)
                pendingDelete = nil
            }
        } message: {
            Text("It moves to Recently Deleted in Settings for 30 days, then it is removed from this device.")
        }
        .alert("Edit Distance", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField(unit.title, text: $editText)
                .keyboardType(.decimalPad)
            Button("Save") { saveEdit() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Use this when the pad's counter was wrong. The walk is marked as edited.")
        }
        .alert("Note", isPresented: Binding(get: { noting != nil }, set: { if !$0 { noting = nil } })) {
            TextField("Note", text: $noteText)
            Button("Save") {
                noting?.notes = noteText
                try? context.save()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var list: some View {
        List {
            Section {
                Picker("Range", selection: $range) {
                    ForEach(ChartRange.allCases) { range in
                        Text(range.rawValue).tag(range)
                    }
                }
                .pickerStyle(.segmented)
                HistoryChart(points: points(), range: range, unit: unit)
            }
            ForEach(months, id: \.month) { month in
                Section(month.month.formatted(.dateTime.month(.wide).year())) {
                    ForEach(month.sessions) { session in
                        NavigationLink {
                            SessionDetailView(session: session)
                        } label: {
                            row(session)
                        }
                        .accessibilityIdentifier("history.row")
                        .swipeActions {
                            Button("Delete", role: .destructive) { pendingDelete = session }
                        }
                        .contextMenu {
                            Button("Edit Distance", systemImage: "pencil") {
                                editText = Fmt.distanceValue(session.distanceM, unit).formatted(.number.precision(.fractionLength(2)))
                                editing = session
                            }
                            Button("Add Note", systemImage: "note.text") {
                                noteText = session.notes
                                noting = session
                            }
                            ShareLink(item: ExportFile.csv([session], name: exportName(session)), preview: SharePreview("Walk CSV")) {
                                Label("Export CSV", systemImage: "tablecells")
                            }
                            ShareLink(item: ExportFile.json([session], name: exportName(session)), preview: SharePreview("Walk JSON")) {
                                Label("Export JSON", systemImage: "curlybraces")
                            }
                            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = session }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Search notes")
    }

    private func row(_ session: WalkSession) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(Fmt.distance(session.distanceM, unit))
                    .font(.headline)
                    .monospacedDigit()
                if session.isPractice {
                    Text("Practice")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if session.status == .active || session.status == .paused {
                    Text("In progress")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
            }
            Text("\(session.startedAt.formatted(date: .abbreviated, time: .shortened)) · \(Fmt.duration(session.movingTimeMs))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if let name = session.padName ?? session.pad?.name {
                Text(name)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func points(now: Date = .now) -> [ChartPoint] {
        let calendar = WalkStore.calendar
        let start: Date
        if let days = range.days {
            start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -(days - 1), to: now) ?? now)
        } else {
            start = kept.map(\.startedAt).min().map { calendar.startOfDay(for: $0) } ?? now
        }
        let inRange = kept.filter { $0.startedAt >= start }
        var buckets: [Date: Int] = [:]
        for session in inRange {
            let key = calendar.dateInterval(of: range.bucket, for: session.startedAt)?.start ?? session.startedAt
            buckets[key, default: 0] += session.distanceM
        }
        var points: [ChartPoint] = []
        var cursor = calendar.dateInterval(of: range.bucket, for: start)?.start ?? start
        var cumulative = 0
        while cursor <= now {
            let metres = buckets[cursor] ?? 0
            cumulative += metres
            points.append(ChartPoint(date: cursor, metres: metres, cumulativeMetres: cumulative))
            guard let next = calendar.date(byAdding: range.bucket, value: 1, to: cursor) else { break }
            cursor = next
        }
        return points
    }

    private func exportName(_ session: WalkSession) -> String {
        "ftmsLedger-walk-" + session.startedAt.formatted(.iso8601.year().month().day().dateSeparator(.dash))
    }

    private func saveEdit() {
        guard let session = editing else { return }
        let normalized = editText.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value >= 0 else { return }
        let metres = unit == .kilometres ? value * 1000 : value * Fmt.metresPerMile
        session.distanceM = Int(metres.rounded())
        session.edited = true
        if session.movingTimeMs > 0 {
            session.avgSpeedFromDistanceCenti = session.distanceM * 360_000 / session.movingTimeMs
        }
        try? context.save()
        WidgetPublisher.publish(context, walking: false, force: true)
    }
}

struct HistoryChart: View {
    var points: [ChartPoint]
    var range: ChartRange
    var unit: DistanceUnit
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Chart {
            ForEach(points) { point in
                BarMark(
                    x: .value("Date", point.date, unit: range.bucket),
                    y: .value("Distance", Fmt.distanceValue(point.metres, unit))
                )
                .foregroundStyle(.tint)
            }
            ForEach(points) { point in
                LineMark(
                    x: .value("Date", point.date, unit: range.bucket),
                    y: .value("Cumulative", Fmt.distanceValue(point.cumulativeMetres, unit))
                )
                .foregroundStyle(.secondary)
                .interpolationMethod(.monotone)
            }
        }
        .chartYAxisLabel(unit.symbol)
        .frame(height: 200)
        .animation(reduceMotion ? nil : .default, value: points)
        .accessibilityChartDescriptor(HistoryChartDescriptor(points: points, range: range, unit: unit))
    }
}

struct HistoryChartDescriptor: AXChartDescriptorRepresentable {
    var points: [ChartPoint]
    var range: ChartRange
    var unit: DistanceUnit

    func makeChartDescriptor() -> AXChartDescriptor {
        let total = points.last?.cumulativeMetres ?? 0
        let maximum = points.map { Fmt.distanceValue($0.metres, unit) }.max() ?? 0
        let xAxis = AXCategoricalDataAxisDescriptor(
            title: range.bucket == .day ? "Day" : "Month",
            categoryOrder: points.map { label(for: $0.date) }
        )
        let yAxis = AXNumericDataAxisDescriptor(
            title: "Distance in \(unit.spokenName)",
            range: 0...max(maximum, 0.01),
            gridlinePositions: []
        ) { value in "\(value.formatted(.number.precision(.fractionLength(2)))) \(unit.spokenName)" }
        let series = AXDataSeriesDescriptor(
            name: "Distance",
            isContinuous: false,
            dataPoints: points.map { AXDataPoint(x: label(for: $0.date), y: Fmt.distanceValue($0.metres, unit)) }
        )
        return AXChartDescriptor(
            title: "Distance, \(range.rawValue.lowercased())",
            summary: "\(range.rawValue): \(Fmt.spokenDistance(total, unit)) in total.",
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: [series]
        )
    }

    private func label(for date: Date) -> String {
        range.bucket == .day ? date.formatted(date: .abbreviated, time: .omitted) : date.formatted(.dateTime.month(.wide).year())
    }
}

#Preview("Light") {
    HistoryView().modelContainer(PreviewSamples.container).environment(WalkModel.preview)
}

#Preview("Dark") {
    HistoryView().modelContainer(PreviewSamples.container).environment(WalkModel.preview).preferredColorScheme(.dark)
}

#Preview("AX5") {
    HistoryView()
        .modelContainer(PreviewSamples.container)
        .environment(WalkModel.preview)
        .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Empty") {
    HistoryView().modelContainer(PreviewSamples.emptyContainer)
}
