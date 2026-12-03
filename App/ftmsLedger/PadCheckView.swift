import FTMSKit
import SwiftData
import SwiftUI

/// What the pad has told this connection, the real-device checklist
/// (PLAN.md 13.3), and pad recordings for new fixtures.
struct PadCheckView: View {
    @Bindable var model: WalkModel
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Pad> { $0.isRemembered }) private var remembered: [Pad]
    @State private var recordings: [URL] = []
    @State private var justSaved: URL?

    private var info: PadDiagnostics { model.diagnostics }
    private var connected: Bool { model.linkState == .connected && !model.isPracticing }

    var body: some View {
        List {
            Section {
                LabeledContent("Pad", value: model.connectedPadName ?? remembered.first?.name ?? "None")
                LabeledContent("Connection", value: connected ? "Connected" : "Not connected")
                LabeledContent("Treadmill Data notifications", value: "\(info.notificationCount)")
                LabeledContent("Parse errors", value: "\(info.parseErrorCount)")
                if let bytes = info.lastTreadmillBytes {
                    hexRow("Last 0x2ACD", bytes)
                }
                if let bad = info.lastBadPayload {
                    hexRow("Last payload that did not parse", bad)
                }
            } header: {
                Text("This Connection")
            } footer: {
                if !connected {
                    Text("Connect to the pad to fill this in. Close the official app first.")
                }
            }
            .monospacedDigit()

            readsSection
            inclineSection
            checklistSection
            recordingSection

            Section {
                NavigationLink("Control Bring-Up", value: SettingsRoute.bringUp)
                    .disabled(!connected)
            } footer: {
                Text("Belt control in Settings stays unavailable until the bring-up passes on this pad.")
            }
        }
        .navigationTitle("Pad Check")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { recordings = Recordings.list() }
    }

    // MARK: Reads

    private var readsSection: some View {
        Section("Read From the Pad") {
            check("Fitness Machine Feature (0x2ACC)", done: info.featureBytes != nil) {
                if let features = info.features, let bytes = info.featureBytes {
                    hexRow("Raw", bytes)
                    Text(featureSummary(features))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            check("Supported Speed Range (0x2AD4)", done: info.speedRange != nil, failed: info.rangeReadFailed.contains(FTMSUUID.supportedSpeedRange)) {
                if let range = info.speedRange {
                    Text("\(Fmt.speed(range.minimumCenti, .kilometres)) – \(Fmt.speed(range.maximumCenti, .kilometres)), step \(Fmt.speed(range.incrementCenti, .kilometres))")
                        .font(.footnote)
                }
            }
            check("Supported Inclination Range (0x2AD5)", done: info.inclinationRange != nil, failed: info.rangeReadFailed.contains(FTMSUUID.supportedInclinationRange)) {
                if let range = info.inclinationRange {
                    Text("\(Fmt.incline(range.minimumDeci)) – \(Fmt.incline(range.maximumDeci)), step \(Fmt.incline(range.incrementDeci)). Compare the step with the remote's LED steps.")
                        .font(.footnote)
                }
            }
            check("Device Information (0x180A)", done: info.deviceInformation[FTMSUUID.modelNumber] != nil) {
                ForEach(deviceRows, id: \.0) { label, value in
                    LabeledContent(label, value: value)
                        .font(.footnote)
                }
                if info.deviceInformation[FTMSUUID.modelNumber] != nil {
                    Text("The model string is a label. It never switches ftmsLedger to miles.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            check("Training Status (0x2AD3)", done: info.trainingStatus != nil) {
                if let status = info.trainingStatus {
                    Text("\(String(describing: status.value)) (0x\(String(status.raw, radix: 16, uppercase: true)))\(status.text.map { ", \"\($0)\"" } ?? "")")
                        .font(.footnote)
                }
            }
            check("Fitness Machine Status (0x2ADA) notified", done: !info.statusLog.isEmpty) {
                ForEach(info.statusLog.prefix(8)) { entry in
                    LabeledContent(entry.date.formatted(date: .omitted, time: .standard), value: Hex.string(entry.bytes))
                        .font(.footnote.monospaced())
                }
                if info.statusLog.isEmpty {
                    Text("Start and stop from the pad's button and from the remote to see opcodes here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var deviceRows: [(String, String)] {
        [
            ("Manufacturer", FTMSUUID.manufacturerName), ("Model", FTMSUUID.modelNumber), ("Serial", FTMSUUID.serialNumber),
            ("Firmware", FTMSUUID.firmwareRevision), ("Hardware", FTMSUUID.hardwareRevision), ("Software", FTMSUUID.softwareRevision),
        ].compactMap { label, key in info.deviceInformation[key].map { (label, $0) } }
    }

    private func featureSummary(_ features: FitnessMachineFeatures) -> String {
        let machine: [(Bool, String)] = [
            (features.averageSpeed, "average speed"), (features.totalDistance, "distance"), (features.inclination, "inclination"),
            (features.elevationGain, "elevation gain"), (features.expendedEnergy, "energy"), (features.heartRate, "heart rate"),
            (features.elapsedTime, "elapsed time"), (features.remainingTime, "remaining time"),
        ]
        let reported = machine.filter(\.0).map(\.1).joined(separator: ", ")
        return "Reports: \(reported.isEmpty ? "nothing flagged" : reported). Speed target: \(features.speedTarget ? "yes" : "no"). Incline target: \(features.inclinationTarget ? "yes" : "no")."
    }

    // MARK: Incline

    private var inclineSection: some View {
        Section {
            if let low = info.reportedInclineMinDeci, let high = info.reportedInclineMaxDeci {
                LabeledContent("Seen this connection", value: low == high ? Fmt.incline(low) : "\(Fmt.incline(low)) – \(Fmt.incline(high))")
                let step = info.inclinationRange?.incrementDeci ?? 5
                Label(
                    high - low >= step ? "The measured field moved. Incline is reported by the pad." : "The field has not moved yet.",
                    systemImage: high - low >= step ? "checkmark.circle.fill" : "circle"
                )
                .foregroundStyle(high - low >= step ? .green : .secondary)
            } else {
                Text(model.inclineFieldObserved ? "Only the not-available value was sent." : "The inclination field has not arrived on this connection.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Incline Field")
        } footer: {
            Text("Record a walk while you change incline from the remote across several LED steps and back to 0 %. Do not use belt control for this pass.")
        }
        .monospacedDigit()
    }

    // MARK: Checklist

    @ViewBuilder
    private var checklistSection: some View {
        if let pad = remembered.first {
            Section {
                ForEach(PadCheckItem.allCases) { item in
                    Toggle(item.title, isOn: Binding(
                        get: { pad.checkedItems.contains(item.rawValue) },
                        set: { on in
                            if on { pad.checkedItems.insert(item.rawValue) } else { pad.checkedItems.remove(item.rawValue) }
                            try? context.save()
                        }
                    ))
                    .font(.subheadline)
                }
            } header: {
                Text("Checked by Eye")
            } footer: {
                Text("Saved on this pad. The reads above are filled in by the app.")
            }
        }
    }

    // MARK: Recording

    private var recordingSection: some View {
        Section {
            if let lines = model.recording {
                Button("Stop Recording", systemImage: "stop.circle.fill", role: .destructive) {
                    justSaved = model.stopRecording()
                    recordings = Recordings.list()
                }
                LabeledContent("Lines captured", value: "\(lines.count)")
                    .monospacedDigit()
            } else {
                Button("Start Recording", systemImage: "record.circle") { model.startRecording() }
                    .disabled(!connected)
                    .accessibilityIdentifier("padcheck.record")
            }
            ForEach(recordings, id: \.self) { url in
                HStack {
                    VStack(alignment: .leading) {
                        Text(url.deletingPathExtension().lastPathComponent)
                            .font(.subheadline.monospaced())
                        if url == justSaved {
                            Text("Just saved")
                                .font(.caption)
                                .foregroundStyle(.tint)
                        }
                    }
                    Spacer()
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share \(url.lastPathComponent)")
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        try? FileManager.default.removeItem(at: url)
                        recordings = Recordings.list()
                    }
                    Button("Replay") { model.startPractice(recording: url) }
                        .tint(.accentColor)
                }
                .contextMenu {
                    Button("Replay as Practice Walk", systemImage: "play") { model.startPractice(recording: url) }
                }
            }
        } header: {
            Text("Recordings")
        } footer: {
            Text("Records every value the pad sends, and every byte the phone writes, in the FTMSKit fixture format. Files stay in ftmsLedger's Documents until you share them. Swipe a recording to replay it as a practice walk.")
        }
    }

    // MARK: Rows

    private func hexRow(_ label: String, _ bytes: [UInt8]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(Hex.string(bytes))
                .font(.footnote.monospaced())
                .textSelection(.enabled)
        }
    }

    private func check(_ title: String, done: Bool, failed: Bool = false, @ViewBuilder detail: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: done ? "checkmark.circle.fill" : failed ? "xmark.circle" : "circle")
                .foregroundStyle(done ? .green : failed ? .red : .secondary)
                .accessibilityValue(done ? "Read" : failed ? "Failed after a retry" : "Not read yet")
            detail()
        }
    }
}

/// The control bring-up checklist (PLAN.md 13.5), one procedure at a time.
///
/// Control is live only while this screen is open. Each step is a single
/// command; the owner confirms what the belt did. Passing marks the pad as
/// verified, which is what makes Belt Control available in Settings.
struct ControlBringUpView: View {
    @Bindable var model: WalkModel
    @Query(filter: #Predicate<Pad> { $0.isRemembered }) private var remembered: [Pad]
    @State private var confirmed: Set<Step> = []
    @State private var speedSent: Int?
    @State private var inclineSent: Int?
    @State private var inclineFieldBefore: Int?

    enum Step: String, CaseIterable {
        case startStop, speed, inclineLED, inclineField, disconnect
    }

    private var belt: BeltController { model.belt }
    private var measuredSpeed: Int? { model.lastRecord?.instantaneousSpeedCenti }
    private var measuredIncline: Int? { model.lastRecord?.inclinationDeci }
    private var required: Set<Step> { [.startStop, .speed, .inclineLED, .disconnect] }
    private var verified: Bool { remembered.first?.controlVerified == true }

    var body: some View {
        List {
            Section {
                Label("The belt will move. Stand off the belt for the first Start, and keep the remote in your hand to stop it.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                if let message = model.beltMessage {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }
                if model.recording == nil {
                    Button("Record This Bring-Up", systemImage: "record.circle") { model.startRecording() }
                } else {
                    Label("Recording", systemImage: "record.circle.fill")
                        .foregroundStyle(.red)
                }
            }

            Section("1. Ranges and channel") {
                status("Speed and incline ranges read", done: model.speedRange != nil && model.inclinationRange != nil)
                if model.rangeReadFailed, model.speedRange == nil || model.inclinationRange == nil {
                    Button("Use the Y5 Listing's Limits") { model.usePublishedY5Ranges() }
                }
                status("Indications on 0x2AD9, notifications on 0x2ADA", done: belt.indicationsEnabled)
            }

            Section {
                status("Control granted (indication 80 00 01)", done: belt.hasPermission)
                Button("Request Control") { model.bringUpRequestControl() }
                    .disabled(!belt.indicationsEnabled || belt.procedureOpen)
            } header: {
                Text("2. Request Control")
            }

            Section {
                HStack {
                    Button("Start", systemImage: "play.fill") { model.beltStart() }
                    Button("Stop", systemImage: "stop.fill", role: .destructive) { model.beltStop() }
                }
                .buttonStyle(.bordered)
                .disabled(!belt.hasPermission)
                observed(.startStop, "The belt started, then stopped")
            } header: {
                Text("3. Start, then Stop at once")
            }

            Section {
                let target = lowSpeedTarget
                Button("Start, then set \(Fmt.speed(target, .kilometres))") {
                    model.beltStart()
                    speedSent = target
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        model.beltSetSpeed(centi: target)
                    }
                }
                .disabled(!belt.hasPermission || model.speedRange == nil)
                if let speedSent {
                    LabeledContent("Measured speed", value: measuredSpeed.map { Fmt.speed($0, .kilometres) } ?? "–")
                    status("Measured speed reached the target", done: measuredSpeed.map { abs($0 - speedSent) <= 30 } ?? false)
                }
                Button("Stop", systemImage: "stop.fill", role: .destructive) { model.beltStop() }
                observed(.speed, "Speed on 0x2ACD moved toward the target, and Stop worked")
            } header: {
                Text("4. Set Target Speed")
            }
            .monospacedDigit()

            Section {
                let target = oneInclineStep
                Button("Set incline to \(Fmt.incline(target))") {
                    inclineFieldBefore = measuredIncline
                    inclineSent = target
                    model.beltSetIncline(deci: target)
                }
                .disabled(!belt.hasPermission || model.inclinationRange == nil)
                if inclineSent != nil {
                    LabeledContent("Measured field before", value: inclineFieldBefore.map(Fmt.incline) ?? "–")
                    LabeledContent("Measured field now", value: measuredIncline.map(Fmt.incline) ?? "–")
                    LabeledContent("Commanded", value: model.lastCommandedInclineDeci.map(Fmt.incline) ?? "not confirmed")
                }
                Button("Return to \(Fmt.incline(model.inclinationRange?.minimumDeci ?? 0))") {
                    model.beltSetIncline(deci: model.inclinationRange?.minimumDeci ?? 0)
                }
                .disabled(!belt.hasPermission || model.inclinationRange == nil)
                Button("Stop", systemImage: "stop.fill", role: .destructive) { model.beltStop() }
                observed(.inclineLED, "The LED incline changed by one step and came back")
                observed(.inclineField, "The measured 0x2ACD field moved with it")
            } header: {
                Text("5. Set Target Inclination")
            } footer: {
                Text("Whether the measured field moves decides if incline counts as reported or commanded. Write down what the LED showed.")
            }
            .monospacedDigit()

            Section {
                observed(.disconnect, "Mid-command, the phone went out of range; on return nothing started and the banner named the remote")
            } header: {
                Text("6. Disconnect")
            }

            Section {
                if verified {
                    Label("Passed on this pad. Belt Control can be turned on in Settings.", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    Button("Reset the Result", role: .destructive) { model.markControlVerified(false) }
                } else {
                    Button("Mark the Bring-Up as Passed") { model.markControlVerified(true) }
                        .disabled(!required.isSubset(of: confirmed))
                        .accessibilityIdentifier("bringup.pass")
                }
            }

            Section("Control Point Traffic") {
                if model.controlLog.isEmpty {
                    Text("Nothing sent yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.controlLog) { entry in
                    VStack(alignment: .leading) {
                        Text(entry.text)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                        Text(entry.date.formatted(date: .omitted, time: .standard))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Control Bring-Up")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.beginBringUp() }
        .onDisappear {
            if model.recording != nil { model.stopRecording() }
            model.endBringUp()
        }
        .confirmationDialog("Start the belt?", isPresented: $model.confirmingStart, titleVisibility: .visible) {
            Button("Start Belt") { model.beltStart(confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The belt will start moving. Stand off the belt for this first Start.")
        }
    }

    /// The range minimum, or 2.0 km/h when the minimum is 1.0.
    private var lowSpeedTarget: Int {
        guard let range = model.speedRange else { return 200 }
        return range.minimumCenti <= 100 ? min(200, range.maximumCenti) : range.minimumCenti
    }

    /// One increment above the minimum, or 1.0 % when the increment is unknown.
    private var oneInclineStep: Int {
        guard let range = model.inclinationRange else { return 10 }
        return min(range.maximumDeci, range.minimumDeci + max(range.incrementDeci, 1))
    }

    private func status(_ title: String, done: Bool) -> some View {
        Label(title, systemImage: done ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(done ? .green : .secondary)
    }

    private func observed(_ step: Step, _ title: String) -> some View {
        Toggle(title, isOn: Binding(
            get: { confirmed.contains(step) },
            set: { if $0 { confirmed.insert(step) } else { confirmed.remove(step) } }
        ))
        .font(.subheadline)
    }
}

#Preview("Light") {
    NavigationStack { PadCheckView(model: .preview) }
        .modelContainer(PreviewSamples.container)
}

#Preview("Dark") {
    NavigationStack { PadCheckView(model: .preview) }
        .modelContainer(PreviewSamples.container)
        .preferredColorScheme(.dark)
}

#Preview("AX5") {
    NavigationStack { PadCheckView(model: .preview) }
        .modelContainer(PreviewSamples.container)
        .environment(\.dynamicTypeSize, .accessibility5)
}

#Preview("Bring-up") {
    NavigationStack { ControlBringUpView(model: .preview) }
        .modelContainer(PreviewSamples.container)
}
