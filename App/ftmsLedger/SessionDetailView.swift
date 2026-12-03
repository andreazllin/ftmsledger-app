import FTMSKit
import SwiftData
import SwiftUI

struct SessionDetailView: View {
    @Bindable var session: WalkSession
    @Query private var settings: [AppSettings]
    @Environment(WalkModel.self) private var model
    @Environment(\.modelContext) private var context
    @State private var uploading = false

    private var unit: DistanceUnit { settings.first?.unit ?? .kilometres }
    private var inclineTrusted: Bool { session.inclineSource == .reported || session.inclineSource == .commanded }

    var body: some View {
        List {
            Section {
                LabeledContent("Distance", value: Fmt.distance(session.distanceM, unit))
                LabeledContent("Moving time", value: Fmt.duration(session.movingTimeMs))
                LabeledContent("Elapsed time", value: Fmt.duration(session.elapsedTimeMs))
                LabeledContent("Average speed, time-weighted", value: Fmt.speed(session.avgSpeedTimeWeightedCenti, unit))
                LabeledContent("Average speed, from distance", value: Fmt.speed(session.avgSpeedFromDistanceCenti, unit))
                LabeledContent("Maximum speed", value: Fmt.speed(session.maxSpeedCenti, unit))
                if let energy = session.energyKcal {
                    LabeledContent("Energy", value: "\(energy) kcal")
                }
                if let heartRate = session.averageHeartRateBPM {
                    LabeledContent("Average heart rate", value: "\(heartRate) bpm")
                }
            }
            .monospacedDigit()

            if session.inclineSource != .unavailable {
                Section {
                    if let average = session.avgInclineDeci {
                        LabeledContent("Average incline, time-weighted", value: Fmt.incline(average))
                    }
                    if let maximum = session.maxInclineDeci {
                        LabeledContent("Maximum incline", value: Fmt.incline(maximum))
                    }
                    LabeledContent("Incline source", value: Fmt.inclineSourceLabel(session.inclineSource))
                    if inclineTrusted, let gain = session.elevationGainMm {
                        LabeledContent("Elevation gain", value: Fmt.elevation(gain))
                    }
                    if inclineTrusted, let loss = session.elevationLossMm, loss > 0 {
                        LabeledContent("Elevation loss", value: Fmt.elevation(loss))
                    }
                } header: {
                    Text("Incline")
                } footer: {
                    if session.inclineSource == .unverified {
                        Text("The pad reported the same incline the whole time, and it has not been checked against the remote, so no elevation is recorded.")
                    } else if session.inclineSource == .commanded {
                        Text("The pad's measured incline did not move, so the average and elevation use the commanded targets.")
                    }
                }
                .monospacedDigit()
            }

            Section {
                DisclosureGroup("How distance was counted") {
                    LabeledContent("Source", value: Fmt.distanceSourceLabel(session.distanceSource))
                    LabeledContent("Edited", value: session.edited ? "Yes" : "No")
                    if let name = session.padName ?? session.pad?.name {
                        LabeledContent("Pad", value: name)
                    }
                    if let distance = session.deviceDistanceAtStartM {
                        LabeledContent("Pad distance at start", value: "\(distance) m")
                    }
                    if let energy = session.deviceEnergyAtStartKcal {
                        LabeledContent("Pad energy at start", value: "\(energy) kcal")
                    }
                    if let elapsed = session.deviceElapsedAtStartS {
                        LabeledContent("Pad clock at start", value: Fmt.duration(elapsed * 1000))
                    }
                    if let padAverage = session.padAverageSpeedCenti {
                        LabeledContent("Pad's own average speed", value: Fmt.speed(padAverage, unit))
                    }
                    Text("Keep ftmsLedger open during the walk.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }

            Section("Notes") {
                TextField("Add a note", text: $session.notes, axis: .vertical)
                    .onSubmit { try? context.save() }
            }

            if !session.isPractice {
                Section("Sharing") {
                    if settings.first?.healthEnabled == true || session.healthSync != .off {
                        LabeledContent("Apple Health", value: label(session.healthSync))
                        if session.healthWorkoutUUID == nil, session.status == .completed, model.health.isAvailable {
                            Button("Save to Apple Health") {
                                Task {
                                    await model.health.write(session, runningThresholdCenti: settings.first?.runningSpeedCenti ?? 800)
                                    try? context.save()
                                }
                            }
                        }
                    }
                    if model.strava.isConnected || session.stravaSync != .off {
                        LabeledContent("Strava", value: label(session.stravaSync))
                        if session.stravaActivityID == nil, model.strava.isConnected, session.status == .completed {
                            Button(uploading ? "Uploading…" : "Upload to Strava") {
                                uploading = true
                                Task {
                                    await model.uploadToStrava(session)
                                    uploading = false
                                }
                            }
                            .disabled(uploading)
                        }
                    }
                }
            }
        }
        .navigationTitle(session.startedAt.formatted(date: .abbreviated, time: .shortened))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Share", systemImage: "square.and.arrow.up") {
                    ShareLink(item: ExportFile.csv([session], name: fileName), preview: SharePreview("Walk CSV")) {
                        Label("CSV", systemImage: "tablecells")
                    }
                    ShareLink(item: ExportFile.json([session], name: fileName), preview: SharePreview("Walk JSON")) {
                        Label("JSON with Samples", systemImage: "curlybraces")
                    }
                }
            }
        }
        .onDisappear { try? context.save() }
    }

    private var fileName: String {
        "ftmsLedger-walk-" + session.startedAt.formatted(.iso8601.year().month().day().dateSeparator(.dash))
    }

    private func label(_ state: SyncState) -> String {
        switch state {
        case .off: "Not sent"
        case .pending: "Sending"
        case .synced: "Saved"
        case .failed: "Failed, will not retry on its own"
        }
    }
}

#Preview("Light") {
    NavigationStack { SessionDetailView(session: PreviewSamples.session) }
        .modelContainer(PreviewSamples.container)
        .environment(WalkModel.preview)
}

#Preview("Dark") {
    NavigationStack { SessionDetailView(session: PreviewSamples.session) }
        .modelContainer(PreviewSamples.container)
        .environment(WalkModel.preview)
        .preferredColorScheme(.dark)
}

#Preview("AX5") {
    NavigationStack { SessionDetailView(session: PreviewSamples.session) }
        .modelContainer(PreviewSamples.container)
        .environment(WalkModel.preview)
        .environment(\.dynamicTypeSize, .accessibility5)
}
