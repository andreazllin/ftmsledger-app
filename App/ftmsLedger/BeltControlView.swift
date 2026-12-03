import FTMSKit
import SwiftUI

/// Start, pause, stop, speed, and incline, inside the Walk tab. Shown only when
/// belt control is on in Settings and a real pad is connected.
///
/// Steppers send when the owner stops tapping, not on every tick. A jump of
/// more than 1.0 km/h or 3.0 percentage points asks first. Stop never asks.
struct BeltControlSection: View {
    @Bindable var model: WalkModel
    var unit: DistanceUnit
    var currentSpeedCenti: Int?
    var currentInclineDeci: Int?

    @State private var speedTarget: Int?
    @State private var inclineTarget: Int?
    @State private var pendingSend: Task<Void, Never>?
    @State private var bigStep: BeltCommand?

    var body: some View {
        Section {
            if let message = model.beltMessage {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.subheadline)
            }
            HStack {
                Button("Start", systemImage: "play.fill") { model.beltStart() }
                    .accessibilityIdentifier("belt.start")
                Button("Pause", systemImage: "pause.fill") { model.beltPause() }
                Button("Stop", systemImage: "stop.fill", role: .destructive) { model.beltStop() }
                    .accessibilityIdentifier("belt.stop")
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity)

            if let range = model.speedRange {
                let target = speedTarget ?? model.lastCommandedSpeedCenti ?? clamp(currentSpeedCenti ?? range.minimumCenti, range.minimumCenti, range.maximumCenti)
                Stepper(value: Binding(get: { target }, set: { schedule(.setSpeed(centi: $0)); speedTarget = $0 }),
                        in: range.minimumCenti...range.maximumCenti,
                        step: max(1, range.incrementCenti)) {
                    LabeledContent("Target speed", value: Fmt.speed(target, unit))
                        .monospacedDigit()
                }
                if range.isPublishedFallback {
                    Text("Speed limits from the Y5 listing, not from the pad.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let range = model.inclinationRange {
                let target = inclineTarget ?? model.lastCommandedInclineDeci ?? clamp(currentInclineDeci ?? range.minimumDeci, range.minimumDeci, range.maximumDeci)
                Stepper(value: Binding(get: { target }, set: { schedule(.setIncline(deci: $0)); inclineTarget = $0 }),
                        in: range.minimumDeci...range.maximumDeci,
                        step: max(1, range.incrementDeci)) {
                    LabeledContent("Target incline", value: Fmt.incline(target))
                        .monospacedDigit()
                }
                if range.isPublishedFallback {
                    Text("Incline limits from the Y5 listing, not from the pad.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if model.speedRange == nil || model.inclinationRange == nil {
                Text("Targets are refused until the pad reports its supported range.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if model.rangeReadFailed {
                    Button("Use the Y5 Listing's Limits") { model.usePublishedY5Ranges() }
                }
            }
        } header: {
            Text("Belt Control")
        } footer: {
            Text("The belt can move. Stay ready to step off, and keep the remote nearby.")
        }
        .confirmationDialog("Start the belt?", isPresented: $model.confirmingStart, titleVisibility: .visible) {
            Button("Start Belt") { model.beltStart(confirmed: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The belt will start moving. Stand on the side rails or be ready to walk.")
        }
        .confirmationDialog(
            "Change by a large step?",
            isPresented: Binding(get: { bigStep != nil }, set: { if !$0 { bigStep = nil } }),
            titleVisibility: .visible
        ) {
            Button("Send") {
                if let bigStep { send(bigStep) }
                bigStep = nil
            }
            Button("Cancel", role: .cancel) {
                speedTarget = nil
                inclineTarget = nil
            }
        } message: {
            Text("This changes the belt by more than 1 km/h or 3 percentage points at once.")
        }
    }

    private func schedule(_ command: BeltCommand) {
        pendingSend?.cancel()
        pendingSend = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            if isBigStep(command) {
                bigStep = command
            } else {
                send(command)
            }
        }
    }

    private func send(_ command: BeltCommand) {
        switch command {
        case let .setSpeed(centi): model.beltSetSpeed(centi: centi)
        case let .setIncline(deci): model.beltSetIncline(deci: deci)
        default: break
        }
    }

    private func isBigStep(_ command: BeltCommand) -> Bool {
        switch command {
        case let .setSpeed(centi): abs(centi - (model.lastCommandedSpeedCenti ?? currentSpeedCenti ?? centi)) > 100
        case let .setIncline(deci): abs(deci - (model.lastCommandedInclineDeci ?? currentInclineDeci ?? deci)) > 30
        default: false
        }
    }

    private func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int {
        min(high, max(low, value))
    }
}

#Preview("Light") {
    List {
        BeltControlSection(model: .previewWalking(inclineDeci: 0), unit: .kilometres, currentSpeedCenti: 300, currentInclineDeci: 0)
    }
    .modelContainer(PreviewSamples.container)
}

#Preview("Dark") {
    List {
        BeltControlSection(model: .previewWalking(inclineDeci: 20), unit: .miles, currentSpeedCenti: 300, currentInclineDeci: 20)
    }
    .modelContainer(PreviewSamples.container)
    .preferredColorScheme(.dark)
}

#Preview("AX5") {
    List {
        BeltControlSection(model: .previewWalking(inclineDeci: 0), unit: .kilometres, currentSpeedCenti: 300, currentInclineDeci: 0)
    }
    .modelContainer(PreviewSamples.container)
    .environment(\.dynamicTypeSize, .accessibility5)
}
