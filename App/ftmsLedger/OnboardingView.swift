import FTMSKit
import SwiftData
import SwiftUI

struct OnboardingView: View {
    @Bindable var model: WalkModel
    @Environment(\.modelContext) private var context
    @Query private var settings: [AppSettings]
    @Query(filter: #Predicate<Pad> { $0.isRemembered }) private var remembered: [Pad]
    @State private var page = 0
    @State private var unit: DistanceUnit = .kilometres
    @State private var healthOn = false

    private let pageCount = 4

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TabView(selection: $page) {
                    bluetoothPage.tag(0)
                    unitsPage.tag(1)
                    healthPage.tag(2)
                    findPage.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                ProgressView(value: Double(page + 1), total: Double(pageCount))
                    .accessibilityLabel("Step \(page + 1) of \(pageCount)")
                    .padding(.horizontal)

                Button {
                    next()
                } label: {
                    Text(page == pageCount - 1 ? "Done" : "Continue")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(page == pageCount - 1 && remembered.isEmpty)
                .accessibilityIdentifier("onboarding.next")
                .padding(.horizontal)

                if page == pageCount - 1 {
                    Button("Practice Without a Pad") {
                        model.stopScan()
                        finish()
                        model.startPractice(.y5Capture)
                    }
                    .accessibilityIdentifier("onboarding.practice")
                }
            }
            .padding(.bottom)
            .navigationTitle("ftmsLedger")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
        .onAppear {
            model.bind(context)
            unit = settings.first?.unit ?? .kilometres
        }
    }

    private var bluetoothPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "figure.walk")
                    .font(.largeTitle)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Your km, without a vendor app")
                    .font(.title.bold())
                Text("ftmsLedger uses Bluetooth to read distance, speed, incline, and time from your walking pad, using the standard Fitness Machine Service.")
                Label("Walks stay on this device. Nothing leaves the phone.", systemImage: "lock")
                Label("No account.", systemImage: "person.crop.circle.badge.xmark")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    private var unitsPage: some View {
        Form {
            Section {
                Picker("Units", selection: $unit) {
                    ForEach(DistanceUnit.allCases) { unit in
                        Text(unit.title).tag(unit)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Units")
            } footer: {
                Text("The pad measures speed in km/h either way. ftmsLedger converts it for display.")
            }
        }
        .onChange(of: unit) { _, newValue in
            WalkStore.settings(in: context).unit = newValue
        }
    }

    private var healthPage: some View {
        Form {
            Section {
                Toggle("Save Walks to Apple Health", isOn: Binding(
                    get: { healthOn },
                    set: { wanted in
                        guard wanted else {
                            healthOn = false
                            return
                        }
                        Task { healthOn = await model.health.requestAuthorization() }
                    }
                ))
                .disabled(!model.health.isAvailable)
                .accessibilityIdentifier("onboarding.health")
            } header: {
                Text("Apple Health")
            } footer: {
                Text(model.health.isAvailable
                    ? "Optional. Each finished walk is saved once as an indoor walk or run. ftmsLedger does not read your Health data. You can change this in Settings."
                    : "Apple Health is not available on this device.")
            }
        }
    }

    /// Built only once the page is showing, so the Bluetooth prompt appears here
    /// and not while the paged view preloads its neighbours.
    @ViewBuilder private var findPage: some View {
        if page == pageCount - 1 {
            PadFinderView(model: model, intro: "Close the HomeFitnessCode app, or any other app connected to the pad, first. The pad usually accepts one phone at a time.")
        } else {
            Color.clear
        }
    }

    private func next() {
        if page < pageCount - 1 {
            withAnimation { page += 1 }
        } else {
            model.stopScan()
            finish()
        }
    }

    private func finish() {
        let settings = WalkStore.settings(in: context)
        settings.unit = unit
        settings.healthEnabled = healthOn
        settings.didFinishOnboarding = true
        try? context.save()
    }
}

/// Finds and remembers a pad. Used by onboarding and by Settings.
struct PadFinderView: View {
    @Bindable var model: WalkModel
    var intro: String
    @Query(filter: #Predicate<Pad> { $0.isRemembered }) private var remembered: [Pad]
    @State private var showAll = false

    var body: some View {
        List {
            Section {
                Text(intro)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section {
                switch model.linkState {
                case .unauthorized:
                    ContentUnavailableView {
                        Label("Bluetooth Not Allowed", systemImage: "antenna.radiowaves.left.and.right.slash")
                    } description: {
                        Text("Allow Bluetooth for ftmsLedger in Settings to read your pad.")
                    } actions: {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                case .poweredOff:
                    ContentUnavailableView("Bluetooth Is Off", systemImage: "antenna.radiowaves.left.and.right.slash", description: Text("Turn Bluetooth on in Control Center."))
                case .unsupported:
                    ContentUnavailableView("Bluetooth Unavailable", systemImage: "exclamationmark.triangle", description: Text("This device cannot connect to a walking pad."))
                default:
                    if let pad = remembered.first, model.connectedPadName != nil || model.linkState == .connecting {
                        Label(pad.name, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .accessibilityIdentifier("finder.chosen")
                    } else if model.discovered.isEmpty {
                        ProgressView("Looking for a walking pad")
                    }
                    ForEach(model.discovered) { pad in
                        Button {
                            model.choose(pad)
                        } label: {
                            LabeledContent {
                                Text("\(pad.advertisement.rssi) dBm")
                                    .monospacedDigit()
                            } label: {
                                Text(pad.name)
                                Text(pad.looksLikeY5 ? "HomeFitnessCode Y5" : pad.advertisesFTMS ? "Fitness Machine Service" : "Unknown service")
                            }
                        }
                        .accessibilityIdentifier("finder.pad")
                    }
                }
            } header: {
                Text("Nearby")
            }
            if let rejected = model.rejectedServiceUUIDs {
                Section("Not a supported pad") {
                    Text("This pad did not expose the standard walking service (0x1826). Services seen: \(rejected.joined(separator: ", ")).")
                        .font(.subheadline)
                }
            }
            Section {
                Toggle("Show Other Devices", isOn: $showAll)
            } footer: {
                Text("Some pads only reveal the walking service after connecting.")
            }
        }
        .onAppear {
            model.activateBluetooth()
            model.startScan(showAll: showAll)
        }
        .onChange(of: showAll) { _, newValue in
            model.startScan(showAll: newValue)
        }
        .onDisappear {
            model.stopScan()
        }
    }
}

#Preview("Light") {
    OnboardingView(model: .preview).modelContainer(PreviewSamples.emptyContainer)
}

#Preview("Dark") {
    OnboardingView(model: .preview).modelContainer(PreviewSamples.emptyContainer).preferredColorScheme(.dark)
}

#Preview("AX5") {
    OnboardingView(model: .preview)
        .modelContainer(PreviewSamples.emptyContainer)
        .environment(\.dynamicTypeSize, .accessibility5)
}
