import FTMSKit
import SwiftData
import SwiftUI

/// The live session, or today's kilometres when no walk is open.
struct WalkView: View {
    @Bindable var model: WalkModel
    @Query(sort: \WalkSession.startedAt, order: .reverse) private var sessions: [WalkSession]
    @Query private var settings: [AppSettings]
    @Query(filter: #Predicate<Pad> { $0.isRemembered }) private var remembered: [Pad]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showFinder = false

    private var unit: DistanceUnit { settings.first?.unit ?? .kilometres }
    private var includePractice: Bool { settings.first?.includePracticeWalks ?? false }
    private var totals: WalkTotals { WalkStore.totals(sessions, includePractice: includePractice) }
    private var controlOn: Bool { settings.first?.controlEnabled ?? false }

    private var streak: Int {
        let calendar = WalkStore.calendar
        let days = Set(WalkStore.kept(sessions, includePractice: includePractice).compactMap {
            calendar.ordinality(of: .day, in: .era, for: $0.startedAt)
        })
        return calendar.ordinality(of: .day, in: .era, for: .now).map { Streak.current(days: days, today: $0) } ?? 0
    }

    var body: some View {
        NavigationStack {
            Group {
                if remembered.isEmpty, !model.isPracticing, !model.isWalking {
                    noPad
                } else {
                    content
                }
            }
            .navigationTitle("Walk")
            .sheet(isPresented: $showFinder) {
                NavigationStack {
                    PadFinderView(model: model, intro: "Close the HomeFitnessCode app first. The pad usually accepts one phone at a time.")
                        .navigationTitle("Find a Pad")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showFinder = false }
                            }
                        }
                }
            }
        }
        .sensoryFeedback(.success, trigger: model.savedCount)
        .alert(
            "Keep this walk?",
            isPresented: Binding(get: { model.pendingNudge != nil }, set: { _ in })
        ) {
            Button("Keep") { model.keepNudge() }
            Button("Discard", role: .destructive) { model.discardNudge() }
        } message: {
            Text("It was under 20 m and 45 seconds of walking, which looks like an accidental nudge of the belt.")
        }
        .onAppear { updateIdleTimer() }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: model.isWalking) { _, _ in updateIdleTimer() }
    }

    private var noPad: some View {
        ContentUnavailableView {
            Label("No walking pad", systemImage: "figure.walk")
        } description: {
            Text("Find a pad that exposes the Fitness Machine Service, or try a practice walk with the pad switched off.")
        } actions: {
            Button("Find a Pad") { showFinder = true }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("walk.findPad")
            Button("Practice Walk") { model.startPractice(.y5Capture) }
                .accessibilityIdentifier("walk.practice")
        }
    }

    private var content: some View {
        List {
            if model.belt.beltMayBeMoving {
                Section {
                    Label("The connection dropped while the belt was moving. It may still be moving: use the remote to stop it.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Button("Dismiss") { model.acknowledgeBeltWarning() }
                }
            }
            Section {
                hero
                if model.summary == nil {
                    goals
                }
            }
            if let summary = model.summary {
                live(summary)
            } else {
                Section {
                    Label {
                        LabeledContent("This week", value: Fmt.distance(totals.weekM, unit))
                    } icon: {
                        Image(systemName: "calendar")
                    }
                    Label {
                        LabeledContent("This month", value: Fmt.distance(totals.monthM, unit))
                    } icon: {
                        Image(systemName: "calendar.badge.clock")
                    }
                    Label {
                        LabeledContent("All time", value: Fmt.distance(totals.allTimeM, unit))
                    } icon: {
                        Image(systemName: "sum")
                    }
                    if let last = model.lastSavedDistanceM {
                        Label {
                            LabeledContent("Last walk", value: Fmt.distance(last, unit))
                        } icon: {
                            Image(systemName: "checkmark.circle")
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Last walk, \(Fmt.distance(last, unit))")
                        .accessibilityIdentifier("walk.last")
                    }
                }
                .monospacedDigit()
            }
            if controlOn, model.controlAvailable {
                BeltControlSection(
                    model: model,
                    unit: unit,
                    currentSpeedCenti: model.summary?.currentSpeedCenti,
                    currentInclineDeci: model.summary?.currentInclineDeci
                )
            }
            Section {
                connection
            }
        }
        .safeAreaInset(edge: .bottom) {
            controls
                .padding()
                .background(.bar)
        }
    }

    // MARK: Hero

    private var hero: some View {
        let walking = model.summary
        let metres = walking?.distanceM ?? totals.todayM
        let caption = walking == nil ? "Today" : (walking?.phase == .paused ? "This walk, paused" : "This walk")
        return VStack(alignment: .leading, spacing: 4) {
            Text(caption)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                distanceText(metres)
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .accessibilityIdentifier(walking == nil ? "walk.today" : "walk.distance")
                Text(unit.symbol)
                    .font(.title2)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(caption), \(Fmt.spokenDistance(metres, unit))")
        .accessibilityIdentifier("walk.hero")
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var goals: some View {
        if let goal = settings.first?.dailyGoalM, goal > 0 {
            goalGauge("Daily goal", value: totals.todayM, goal: goal)
        }
        if let goal = settings.first?.weeklyGoalM, goal > 0 {
            goalGauge("Weekly goal", value: totals.weekM, goal: goal)
        }
        if streak > 0 {
            Label("\(streak)-day streak", systemImage: "flame")
                .accessibilityIdentifier("walk.streak")
        }
    }

    private func goalGauge(_ title: String, value: Int, goal: Int) -> some View {
        Gauge(value: Double(min(value, goal)), in: 0...Double(goal)) {
            Text(title)
        } currentValueLabel: {
            Text("\(Fmt.distanceNumber(value, unit)) of \(Fmt.distance(goal, unit))")
                .monospacedDigit()
        }
        .tint(value >= goal ? .green : .accentColor)
        .accessibilityValue(value >= goal ? "Reached" : "\(Fmt.spokenDistance(value, unit)) of \(Fmt.spokenDistance(goal, unit))")
    }

    @ViewBuilder
    private func distanceText(_ metres: Int) -> some View {
        let text = Text(Fmt.distanceNumber(metres, unit))
        if reduceMotion {
            text
        } else {
            text
                .contentTransition(.numericText())
                .animation(.default, value: metres)
        }
    }

    // MARK: Live session

    @ViewBuilder
    private func live(_ summary: SessionSummary) -> some View {
        Section {
            speedGauge(summary)
            Label {
                LabeledContent("Moving time", value: Fmt.duration(summary.movingTimeMs))
            } icon: {
                Image(systemName: "clock")
            }
            Label {
                LabeledContent("Elapsed time", value: Fmt.duration(summary.elapsedTimeMs))
            } icon: {
                Image(systemName: "timer")
            }
            if model.inclineFieldObserved || summary.inclineSource != .unavailable {
                inclineRow(summary)
            }
            if let kcal = summary.energyKcal {
                Label {
                    LabeledContent("Energy", value: "\(kcal) kcal")
                } icon: {
                    Image(systemName: "flame")
                }
            }
            if summary.energyRatesEverNonZero, let perHour = summary.energyPerHourKcal {
                Label {
                    LabeledContent("Energy rate", value: "\(perHour) kcal/h")
                } icon: {
                    Image(systemName: "flame.circle")
                }
            }
            if let heartRate = summary.heartRateBPM {
                Label {
                    LabeledContent("Heart rate", value: "\(heartRate) bpm")
                } icon: {
                    Image(systemName: "heart")
                }
            }
            if let remaining = summary.remainingTimeS {
                Label {
                    LabeledContent("Remaining", value: Fmt.duration(remaining * 1000))
                } icon: {
                    Image(systemName: "hourglass")
                }
            }
        }
        .monospacedDigit()
    }

    private func speedGauge(_ summary: SessionSummary) -> some View {
        let maximum = model.speedRange?.maximumCenti ?? 1000
        let current = min(summary.currentSpeedCenti ?? 0, maximum)
        let fast = current >= maximum * 8 / 10
        return Gauge(value: Fmt.speedValue(current, unit), in: 0...Fmt.speedValue(maximum, unit)) {
            Text("Speed")
        } currentValueLabel: {
            Text(Fmt.speed(current, unit) + (fast ? ", fast" : ""))
        }
        .tint(fast ? .orange : .accentColor)
        .accessibilityLabel("Speed")
        .accessibilityValue("\((Double(current) / 100).formatted(.number.precision(.fractionLength(1)))) kilometres per hour")
        .animation(reduceMotion ? nil : .default, value: current)
    }

    private func inclineRow(_ summary: SessionSummary) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                LabeledContent("Incline", value: summary.currentInclineDeci.map(Fmt.incline) ?? "–")
                    .accessibilityIdentifier("walk.incline")
                if summary.inclineSource == .unverified {
                    Text("Not checked against the remote")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("walk.incline.unverified")
                } else if summary.inclineSource == .commanded, let target = summary.commandedInclineDeci {
                    Text("Commanded \(Fmt.incline(target))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: "mountain.2.fill")
        }
    }

    // MARK: Connection and controls

    private var connection: some View {
        let (text, color, symbol): (String, Color, String) = switch model.linkState {
        case .connected: ("Connected", .green, "antenna.radiowaves.left.and.right")
        case .reconnecting, .connecting: ("Reconnecting", .yellow, "antenna.radiowaves.left.and.right")
        case .outOfRange: ("Pad out of range", .orange, "antenna.radiowaves.left.and.right.slash")
        case .poweredOff: ("Bluetooth is off", .red, "antenna.radiowaves.left.and.right.slash")
        case .unauthorized: ("Bluetooth not allowed", .red, "antenna.radiowaves.left.and.right.slash")
        case .unsupported: ("Bluetooth unavailable", .red, "antenna.radiowaves.left.and.right.slash")
        case .scanning: ("Looking for the pad", .secondary, "magnifyingglass")
        case .idle: ("Not connected", .secondary, "antenna.radiowaves.left.and.right.slash")
        }
        return VStack(alignment: .leading, spacing: 4) {
            Label(text, systemImage: symbol)
                .foregroundStyle(color)
                .accessibilityIdentifier("walk.connection")
            if let name = model.connectedPadName ?? remembered.first?.name {
                Text(model.isPracticing ? "Practice: \(model.practiceTitle ?? name)" : name)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if model.linkState == .outOfRange || model.linkState == .idle, !model.isPracticing, !remembered.isEmpty {
                Text("If the HomeFitnessCode app is open, close it. The pad usually accepts one phone at a time. Keep ftmsLedger open during the walk.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        HStack {
            if let summary = model.summary {
                if summary.phase == .paused {
                    Button("Resume", systemImage: "play.fill") { model.resume() }
                        .accessibilityIdentifier("walk.resume")
                } else {
                    Button("Pause", systemImage: "pause.fill") { model.pause() }
                        .accessibilityIdentifier("walk.pause")
                }
                Button("Stop", systemImage: "stop.fill", role: .destructive) { model.stop() }
                    .accessibilityIdentifier("walk.stop")
            } else if model.isPracticing {
                Button("End Practice", systemImage: "xmark") { model.stopPractice() }
            } else {
                Button("Start Walk", systemImage: "figure.walk") { model.startManually() }
                    .disabled(model.linkState != .connected)
                    .accessibilityIdentifier("walk.start")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .frame(maxWidth: .infinity)
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = model.isWalking
    }
}

#Preview("Light") {
    WalkView(model: .previewWalking(inclineDeci: 0)).modelContainer(PreviewSamples.container)
}

#Preview("Dark") {
    WalkView(model: .previewWalking(inclineDeci: 35)).modelContainer(PreviewSamples.container).preferredColorScheme(.dark)
}

#Preview("AX5") {
    WalkView(model: .previewWalking(inclineDeci: 0))
        .modelContainer(PreviewSamples.container)
        .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Idle") {
    WalkView(model: .preview).modelContainer(PreviewSamples.container)
}

#Preview("Incline unavailable") {
    WalkView(model: .previewWalking(inclineDeci: nil)).modelContainer(PreviewSamples.container)
}

#Preview("Empty") {
    WalkView(model: .preview).modelContainer(PreviewSamples.emptyContainer)
}
