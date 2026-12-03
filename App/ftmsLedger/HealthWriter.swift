import FTMSKit
import Foundation
import HealthKit

/// Writes a completed walk to Apple Health as one indoor workout. Write-only.
///
/// `HKWorkoutBuilder`, finished at the end of the session. No route: an indoor
/// belt has no locations, and incline goes in metadata, never altitude samples.
/// The session id in metadata is the retry identity, so a second attempt finds
/// the first workout instead of writing another.
@MainActor
final class HealthWriter {
    static let sessionIDKey = "ftmsLedgerSessionID"
    static let inclineSourceKey = "ftmsLedgerInclineSource"
    static let averageInclineKey = "ftmsLedgerAverageInclinePercent"

    private lazy var store = HKHealthStore()

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    private func shareTypes(heartRate: Bool) -> Set<HKSampleType> {
        var types: Set<HKSampleType> = [
            HKObjectType.workoutType(),
            HKQuantityType(.distanceWalkingRunning),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.walkingSpeed),
            HKQuantityType(.runningSpeed),
        ]
        if heartRate { types.insert(HKQuantityType(.heartRate)) }
        return types
    }

    /// Asks to share workouts, distance, energy, and speed. No read access.
    func requestAuthorization(heartRate: Bool = false) async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: shareTypes(heartRate: heartRate), read: [])
            return store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
        } catch {
            return false
        }
    }

    /// Writes one walk. Safe to call again: an existing workout is found, not duplicated.
    func write(_ session: WalkSession, runningThresholdCenti: Int) async {
        guard isAvailable, session.healthWorkoutUUID == nil, session.status == .completed else { return }
        guard let plan = HealthWorkoutPlan.make(
            isPractice: session.isPractice,
            distanceM: session.distanceM,
            avgSpeedTimeWeightedCenti: session.avgSpeedTimeWeightedCenti,
            runningThresholdCenti: runningThresholdCenti,
            energyKcal: session.energyKcal,
            inclineSource: session.inclineSource,
            avgInclineDeci: session.avgInclineDeci,
            elevationGainMm: session.elevationGainMm,
            elevationLossMm: session.elevationLossMm
        ) else { return }

        session.healthSyncRaw = SyncState.pending.rawValue
        if let existing = await existingWorkout(for: session.id) {
            session.healthWorkoutUUID = existing
            session.healthSyncRaw = SyncState.synced.rawValue
            return
        }
        let samples = session.samples.sorted { $0.monoMs < $1.monoMs }
        let hasHeartRate = samples.contains { $0.heartRate != nil }
        if hasHeartRate { _ = await requestAuthorization(heartRate: true) }

        let start = session.startedAt
        let end = max(session.endedAt ?? start.addingTimeInterval(Double(session.elapsedTimeMs) / 1000), start.addingTimeInterval(1))
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = plan.activity == .running ? .running : .walking
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())

        do {
            try await builder.beginCollection(at: start)
            var quantities: [HKSample] = [
                HKQuantitySample(
                    type: HKQuantityType(.distanceWalkingRunning),
                    quantity: HKQuantity(unit: .meter(), doubleValue: Double(plan.distanceM)),
                    start: start,
                    end: end
                ),
            ]
            if let kcal = plan.energyKcal, kcal > 0 {
                quantities.append(HKQuantitySample(
                    type: HKQuantityType(.activeEnergyBurned),
                    quantity: HKQuantity(unit: .kilocalorie(), doubleValue: Double(kcal)),
                    start: start,
                    end: end
                ))
            }
            let speedType = HKQuantityType(plan.activity == .running ? .runningSpeed : .walkingSpeed)
            let metresPerSecond = HKUnit.meter().unitDivided(by: .second())
            for sample in samples where sample.recordedAt >= start && sample.recordedAt <= end {
                if let speed = sample.speedCenti, speed > 0 {
                    quantities.append(HKQuantitySample(
                        type: speedType,
                        quantity: HKQuantity(unit: metresPerSecond, doubleValue: Double(speed) / 360),
                        start: sample.recordedAt,
                        end: sample.recordedAt
                    ))
                }
                if let heartRate = sample.heartRate, heartRate > 0 {
                    quantities.append(HKQuantitySample(
                        type: HKQuantityType(.heartRate),
                        quantity: HKQuantity(unit: .count().unitDivided(by: .minute()), doubleValue: Double(heartRate)),
                        start: sample.recordedAt,
                        end: sample.recordedAt
                    ))
                }
            }
            try await builder.addSamples(quantities)

            var events: [HKWorkoutEvent] = []
            for pause in session.pauseIntervals where pause.start >= start && pause.end <= end {
                events.append(HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: pause.start, duration: 0), metadata: nil))
                events.append(HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: pause.end, duration: 0), metadata: nil))
            }
            if !events.isEmpty { try await builder.addWorkoutEvents(events) }

            var metadata: [String: Any] = [
                HKMetadataKeyIndoorWorkout: true,
                Self.sessionIDKey: session.id.uuidString,
            ]
            if let ascended = plan.elevationAscendedM {
                metadata[HKMetadataKeyElevationAscended] = HKQuantity(unit: .meter(), doubleValue: ascended)
            }
            if let descended = plan.elevationDescendedM {
                metadata[HKMetadataKeyElevationDescended] = HKQuantity(unit: .meter(), doubleValue: descended)
            }
            if let incline = plan.averageInclinePercent {
                metadata[Self.averageInclineKey] = HKQuantity(unit: .percent(), doubleValue: incline / 100)
            }
            if let source = plan.inclineSource {
                metadata[Self.inclineSourceKey] = source.rawValue
            }
            try await builder.addMetadata(metadata)
            try await builder.endCollection(at: end)
            let workout = try await builder.finishWorkout()
            session.healthWorkoutUUID = workout?.uuid
            session.healthSyncRaw = workout == nil ? SyncState.failed.rawValue : SyncState.synced.rawValue
        } catch {
            builder.discardWorkout()
            session.healthSyncRaw = SyncState.failed.rawValue
        }
    }

    /// A workout this app already wrote for the session. HealthKit returns an
    /// app's own samples even without read access.
    private func existingWorkout(for id: UUID) async -> UUID? {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: Self.sessionIDKey, allowedValues: [id.uuidString])
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [], limit: 1)
        return try? await descriptor.result(for: store).first?.uuid
    }
}
