import FTMSKit
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Bindable var model: WalkModel
    @Environment(\.modelContext) private var context
    @Query private var settingsRows: [AppSettings]
    @Query(filter: #Predicate<Pad> { $0.isRemembered }) private var remembered: [Pad]
    @Query(sort: \WalkSession.startedAt, order: .reverse) private var sessions: [WalkSession]
    @State private var confirmDeleteAll = false
    @State private var confirmControl = false
    @State private var importing = false
    @State private var importCandidates: [ExportedWalk] = []
    @State private var importConflicts = 0
    @State private var importMessage: String?
    @State private var backfilling = false

    var body: some View {
        NavigationStack {
            Group {
                if let settings = settingsRows.first {
                    form(settings)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Settings")
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .pad: PadSettingsView(model: model)
                case .padCheck: PadCheckView(model: model)
                case .bringUp: ControlBringUpView(model: model)
                case .goals:
                    if let settings = settingsRows.first { GoalsView(settings: settings, onChange: model.settingsChanged) }
                case .strava:
                    if let settings = settingsRows.first { StravaSettingsView(model: model, settings: settings) }
                case .recentlyDeleted: RecentlyDeletedView()
                }
            }
        }
    }

    private var exportable: [WalkSession] {
        // Practice walks are left out of the default export.
        WalkStore.kept(sessions, includePractice: false).filter { $0.status == .completed }
    }

    private func form(_ settings: AppSettings) -> some View {
        @Bindable var settings = settings
        return Form {
            Section("Pad") {
                NavigationLink(value: SettingsRoute.pad) {
                    LabeledContent("Walking pad", value: remembered.first?.name ?? "None")
                }
                if let pad = remembered.first {
                    if let model = pad.modelNumber {
                        LabeledContent("Model", value: model)
                    }
                    if let firmware = pad.firmwareRevision {
                        LabeledContent("Firmware", value: firmware)
                    }
                }
            }

            Section {
                Picker("Units", selection: $settings.unitRaw) {
                    ForEach(DistanceUnit.allCases) { unit in
                        Text(unit.title).tag(unit.rawValue)
                    }
                }
            } header: {
                Text("Units")
            } footer: {
                Text("The pad measures speed in km/h either way.")
            }
            .onChange(of: settings.unitRaw) { _, _ in model.settingsChanged() }

            Section {
                Toggle("Start Walks Automatically", isOn: $settings.autoStart)
                Stepper(value: $settings.stopDebounceSeconds, in: 5...120, step: 5) {
                    LabeledContent("Pause after stopped", value: "\(settings.stopDebounceSeconds) s")
                        .monospacedDigit()
                }
            } header: {
                Text("Walk Detection")
            } footer: {
                Text("A walk starts when the belt moves and pauses when it stays stopped. Two more minutes paused ends it.")
            }
            .onChange(of: settings.autoStart) { _, _ in model.settingsChanged() }
            .onChange(of: settings.stopDebounceSeconds) { _, _ in model.settingsChanged() }

            Section {
                Toggle("Belt Control", isOn: Binding(
                    get: { settings.controlEnabled },
                    set: { wanted in
                        if wanted {
                            confirmControl = true
                        } else {
                            settings.controlEnabled = false
                            model.settingsChanged()
                        }
                    }
                ))
                .accessibilityIdentifier("settings.control")
                .disabled(!settings.controlEnabled && remembered.first?.controlVerified != true)
                if remembered.first?.controlVerified != true {
                    NavigationLink("Run the Control Bring-Up", value: SettingsRoute.bringUp)
                    .disabled(model.linkState != .connected || model.isPracticing)
                }
                if settings.controlEnabled {
                    if let speed = model.speedRange {
                        LabeledContent("Speed range", value: "\(Fmt.speed(speed.minimumCenti, settings.unit)) – \(Fmt.speed(speed.maximumCenti, settings.unit))")
                    }
                    if let incline = model.inclinationRange {
                        LabeledContent("Incline range", value: "\(Fmt.incline(incline.minimumDeci)) – \(Fmt.incline(incline.maximumDeci)), step \(Fmt.incline(incline.incrementDeci))")
                    }
                }
            } header: {
                Text("Belt Control")
            } footer: {
                Text("Lets the phone start, pause, and stop the belt and set its speed and incline, clamped to the range the pad reports. The belt can move. Off by default, and unavailable until the bring-up has passed on this pad.")
            }
            .monospacedDigit()
            .confirmationDialog("Turn on belt control?", isPresented: $confirmControl, titleVisibility: .visible) {
                Button("Turn On") {
                    settings.controlEnabled = true
                    model.settingsChanged()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The phone will be able to move the belt. The first Start of each connection still asks. Keep the remote nearby: if the connection drops, the belt may keep moving.")
            }

            Section("Goals") {
                NavigationLink(value: SettingsRoute.goals) {
                    LabeledContent("Daily", value: settings.dailyGoalM.map { Fmt.distance($0, settings.unit) } ?? "Not set")
                }
                LabeledContent("Weekly", value: settings.weeklyGoalM.map { Fmt.distance($0, settings.unit) } ?? "Not set")
            }
            .monospacedDigit()

            Section {
                Toggle("Save Walks to Apple Health", isOn: Binding(
                    get: { settings.healthEnabled },
                    set: { wanted in
                        guard wanted else {
                            settings.healthEnabled = false
                            return
                        }
                        Task {
                            settings.healthEnabled = await model.health.requestAuthorization()
                        }
                    }
                ))
                .disabled(!model.health.isAvailable)
                if settings.healthEnabled {
                    Stepper(value: $settings.runningSpeedCenti, in: 400...1500, step: 50) {
                        LabeledContent("Counts as a run from", value: Fmt.speed(settings.runningSpeedCenti, settings.unit))
                            .monospacedDigit()
                    }
                    Button(backfilling ? "Saving…" : "Save Earlier Walks") {
                        backfilling = true
                        Task {
                            let count = await model.backfillHealth()
                            importMessage = "\(count) earlier \(count == 1 ? "walk" : "walks") saved to Apple Health."
                            backfilling = false
                        }
                    }
                    .disabled(backfilling)
                }
            } header: {
                Text("Apple Health")
            } footer: {
                Text(model.health.isAvailable
                    ? "Each finished walk is saved once as an indoor workout with its distance, energy when the pad sends it, and elevation only when incline was checked. Turning this off deletes nothing already in Health."
                    : "Apple Health is not available on this device.")
            }

            Section {
                NavigationLink(value: SettingsRoute.strava) {
                    LabeledContent("Strava", value: model.strava.isConnected ? (model.strava.athleteName ?? "Connected") : "Off")
                }
            } footer: {
                Text("The only feature that uses the network. Off until you connect an account.")
            }

            Section {
                Toggle("Include Practice Walks in Totals", isOn: $settings.includePracticeWalks)
                    .accessibilityIdentifier("settings.includePractice")
                    .onChange(of: settings.includePracticeWalks) { _, _ in model.settingsChanged() }
                ForEach(SimulatorScenario.practice) { scenario in
                    Button(scenario.title) { model.startPractice(scenario) }
                        .disabled(model.isPracticing || (model.isWalking && !model.isPracticing))
                }
                if model.isPracticing {
                    Button("End Practice", role: .destructive) { model.stopPractice() }
                }
            } header: {
                Text("Practice")
            } footer: {
                Text("A practice walk replays recorded pad data with the belt off. It is saved as practice and stays out of totals, widgets, Health, and export unless included.")
            }

            Section("Data") {
                ShareLink(item: ExportFile.csv(exportable, name: "ftmsLedger-walks"), preview: SharePreview("All walks, CSV")) {
                    Label("Export CSV", systemImage: "tablecells")
                }
                .disabled(exportable.isEmpty)
                ShareLink(item: ExportFile.json(exportable, name: "ftmsLedger-walks"), preview: SharePreview("All walks, JSON")) {
                    Label("Export JSON", systemImage: "curlybraces")
                }
                .disabled(exportable.isEmpty)
                Button("Import…", systemImage: "square.and.arrow.down") { importing = true }
                NavigationLink(value: SettingsRoute.recentlyDeleted) {
                    LabeledContent("Recently Deleted", value: "\(sessions.filter { $0.status == .discarded }.count)")
                }
                Button("Delete All Walks", role: .destructive) { confirmDeleteAll = true }
                    .confirmationDialog("Delete every walk?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                        Button("Delete All Walks", role: .destructive) {
                            WalkStore.deleteAll(in: context)
                            model.settingsChanged()
                        }
                    } message: {
                        Text("This cannot be undone. Walks already in Apple Health or Strava stay there.")
                    }
            }

            Section {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
            } header: {
                Text("About")
            } footer: {
                Text("Walks stay on this device. Uninstalling ftmsLedger removes them.")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .commaSeparatedText, .plainText]) { result in
            guard case let .success(url) = result else { return }
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                importMessage = "The file could not be read."
                return
            }
            let walks = Exchange.parse(data)
            guard !walks.isEmpty else {
                importMessage = "No ftmsLedger walks were found in that file."
                return
            }
            let conflicts = Exchange.conflicts(walks, in: context)
            if conflicts.isEmpty {
                finishImport(walks, replacing: false)
            } else {
                importCandidates = walks
                importConflicts = conflicts.count
            }
        }
        .confirmationDialog(
            "\(importConflicts) of these walks already exist.",
            isPresented: Binding(get: { importConflicts > 0 }, set: { if !$0 { importConflicts = 0 } }),
            titleVisibility: .visible
        ) {
            Button("Replace Existing Walks", role: .destructive) { finishImport(importCandidates, replacing: true) }
            Button("Import Only New Walks") { finishImport(importCandidates, replacing: false) }
            Button("Cancel", role: .cancel) { importCandidates = [] }
        }
        .alert("Data", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
    }

    private func finishImport(_ walks: [ExportedWalk], replacing: Bool) {
        let count = Exchange.importWalks(walks, replacingExisting: replacing, into: context)
        importCandidates = []
        importConflicts = 0
        importMessage = "Imported \(count) \(count == 1 ? "walk" : "walks")."
        model.settingsChanged()
    }
}

struct GoalsView: View {
    @Bindable var settings: AppSettings
    var onChange: () -> Void
    @State private var daily = ""
    @State private var weekly = ""

    var body: some View {
        Form {
            Section {
                TextField("Daily goal in \(settings.unit.spokenName)", text: $daily)
                    .keyboardType(.decimalPad)
                    .accessibilityIdentifier("goals.daily")
            } header: {
                Text("Daily")
            } footer: {
                Text("Leave empty for no daily goal.")
            }
            Section("Weekly") {
                TextField("Weekly goal in \(settings.unit.spokenName)", text: $weekly)
                    .keyboardType(.decimalPad)
            }
        }
        .navigationTitle("Goals")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            daily = settings.dailyGoalM.map { Fmt.distanceNumber($0, settings.unit) } ?? ""
            weekly = settings.weeklyGoalM.map { Fmt.distanceNumber($0, settings.unit) } ?? ""
        }
        .onDisappear {
            settings.dailyGoalM = metres(daily)
            settings.weeklyGoalM = metres(weekly)
            onChange()
        }
    }

    private func metres(_ text: String) -> Int? {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), value > 0 else { return nil }
        return Int((settings.unit == .kilometres ? value * 1000 : value * Fmt.metresPerMile).rounded())
    }
}

struct StravaSettingsView: View {
    @Bindable var model: WalkModel
    @Bindable var settings: AppSettings
    @State private var secret = ""
    @State private var working = false

    var body: some View {
        Form {
            if model.strava.isConnected {
                Section {
                    LabeledContent("Account", value: model.strava.athleteName ?? "Connected")
                    Toggle("Upload Finished Walks", isOn: $settings.stravaAutoUpload)
                    Button("Disconnect", role: .destructive) {
                        Task { await model.strava.disconnect() }
                    }
                } footer: {
                    Text("Each walk is sent as a manual indoor activity: sport, start time, elapsed time, distance, and your note. Disconnecting deletes the token from this phone. Failed uploads stay here and can be retried from the walk.")
                }
            } else {
                Section {
                    TextField("Client ID", text: $settings.stravaClientID)
                        .keyboardType(.numberPad)
                        .textContentType(.username)
                    SecureField(model.strava.hasSecret ? "Client Secret (saved)" : "Client Secret", text: $secret)
                        .textContentType(.password)
                } header: {
                    Text("Your Strava API Application")
                } footer: {
                    Text("Create an application at strava.com/settings/api with the Authorization Callback Domain set to localhost. The secret is kept in the Keychain.")
                }
                Section {
                    Button(working ? "Connecting…" : "Connect to Strava") {
                        if !secret.isEmpty { model.strava.saveSecret(secret) }
                        secret = ""
                        working = true
                        Task {
                            do {
                                try await model.strava.connect(clientID: settings.stravaClientID.trimmingCharacters(in: .whitespaces))
                            } catch {
                                model.stravaError = error.localizedDescription
                            }
                            working = false
                        }
                    }
                    .disabled(working || settings.stravaClientID.isEmpty || (secret.isEmpty && !model.strava.hasSecret))
                }
            }
        }
        .navigationTitle("Strava")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct RecentlyDeletedView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<WalkSession> { $0.statusRaw == "discarded" }, sort: \WalkSession.startedAt, order: .reverse)
    private var discarded: [WalkSession]
    @Query private var settings: [AppSettings]

    var body: some View {
        List {
            if discarded.isEmpty {
                ContentUnavailableView("Nothing Deleted", systemImage: "trash", description: Text("Deleted walks stay here for 30 days."))
            }
            ForEach(discarded) { session in
                VStack(alignment: .leading) {
                    Text(Fmt.distance(session.distanceM, settings.first?.unit ?? .kilometres))
                        .font(.headline)
                        .monospacedDigit()
                    Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button("Delete Now", role: .destructive) { WalkStore.delete(session, in: context) }
                    Button("Restore") {
                        session.restore()
                        try? context.save()
                        WidgetPublisher.publish(context, walking: false, force: true)
                    }
                    .tint(.accentColor)
                }
            }
        }
        .navigationTitle("Recently Deleted")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct PadSettingsView: View {
    @Bindable var model: WalkModel
    @Query(filter: #Predicate<Pad> { $0.isRemembered }) private var remembered: [Pad]
    @State private var finding = false

    var body: some View {
        Group {
            if finding || remembered.isEmpty {
                PadFinderView(model: model, intro: "Close the HomeFitnessCode app first. The pad usually accepts one phone at a time.")
            } else if let pad = remembered.first {
                Form {
                    Section {
                        LabeledContent("Name", value: pad.name)
                        if let manufacturer = pad.manufacturer { LabeledContent("Manufacturer", value: manufacturer) }
                        if let modelNumber = pad.modelNumber { LabeledContent("Model", value: modelNumber) }
                        if let serial = pad.serialNumber { LabeledContent("Serial", value: serial) }
                        if let firmware = pad.firmwareRevision { LabeledContent("Firmware", value: firmware) }
                        if let hardware = pad.hardwareRevision { LabeledContent("Hardware", value: hardware) }
                        if let software = pad.softwareRevision { LabeledContent("Software", value: software) }
                    }
                    Section("Read from the pad") {
                        if let minimum = pad.speedMinCenti, let maximum = pad.speedMaxCenti {
                            LabeledContent("Speed range", value: "\(Fmt.speed(minimum, .kilometres)) – \(Fmt.speed(maximum, .kilometres))")
                        }
                        if let minimum = pad.inclineMinDeci, let maximum = pad.inclineMaxDeci {
                            LabeledContent("Incline range", value: "\(Fmt.incline(minimum)) – \(Fmt.incline(maximum))")
                        }
                        if let step = pad.inclineStepDeci {
                            LabeledContent("Incline step", value: Fmt.incline(step))
                        }
                        LabeledContent("Incline field", value: pad.inclineFieldObserved ? "Sent" : "Not seen yet")
                    }
                    .monospacedDigit()
                    Section {
                        NavigationLink("Pad Check", value: SettingsRoute.padCheck)
                        NavigationLink("Control Bring-Up", value: SettingsRoute.bringUp)
                            .disabled(model.linkState != .connected || model.isPracticing)
                        LabeledContent("Belt control checklist", value: pad.controlVerified ? "Passed" : "Not done")
                    }
                    Section {
                        Button("Find Another Pad") { finding = true }
                        Button("Forget This Pad", role: .destructive) { model.forgetPad() }
                    }
                }
            }
        }
        .navigationTitle("Walking Pad")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Every screen in the Settings stack is pushed by value from one destination
/// table. Destination-closure links rebuilt their pushed screens on every
/// parent update, which looped once three screens were stacked.
enum SettingsRoute: Hashable {
    case pad, padCheck, bringUp, goals, strava, recentlyDeleted
}

#Preview("Light") {
    SettingsView(model: .preview).modelContainer(PreviewSamples.container)
}

#Preview("Dark") {
    SettingsView(model: .preview).modelContainer(PreviewSamples.container).preferredColorScheme(.dark)
}

#Preview("AX5") {
    SettingsView(model: .preview)
        .modelContainer(PreviewSamples.container)
        .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Goals") {
    NavigationStack { GoalsView(settings: AppSettings(), onChange: {}) }
        .modelContainer(PreviewSamples.container)
}

#Preview("Goals, AX5") {
    NavigationStack { GoalsView(settings: AppSettings(), onChange: {}) }
        .modelContainer(PreviewSamples.container)
        .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Strava") {
    NavigationStack { StravaSettingsView(model: .preview, settings: AppSettings()) }
        .modelContainer(PreviewSamples.container)
        .preferredColorScheme(.dark)
}

#Preview("Recently Deleted") {
    NavigationStack { RecentlyDeletedView() }
        .modelContainer(PreviewSamples.container)
}
