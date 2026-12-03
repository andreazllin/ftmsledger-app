import Foundation
import FTMSKit
import SwiftData

/// A pad this install has connected to.
@Model
final class Pad {
    var id: UUID
    /// `CBPeripheral.identifier`, stable for this app install.
    var platformIdentifier: UUID
    var name: String
    var lastSeenAt: Date
    var featureMask: Int
    var targetMask: Int
    /// 1 or 2 once disambiguated.
    var paceWidth: Int?
    var speedMinCenti: Int?
    var speedMaxCenti: Int?
    var speedStepCenti: Int?
    var inclineMinDeci: Int?
    var inclineMaxDeci: Int?
    var inclineStepDeci: Int?
    /// Comma-separated, when `0x1826` was absent.
    var rejectedServiceUUIDs: String?
    var manufacturer: String?
    var modelNumber: String?
    var serialNumber: String?
    var firmwareRevision: String?
    var hardwareRevision: String?
    var softwareRevision: String?
    /// `0x2ACD` flag bit 3 seen at least once.
    var inclineFieldObserved: Bool
    /// The control bring-up checklist passed on this pad.
    var controlVerified: Bool
    /// The pad ftmsLedger reconnects to.
    var isRemembered: Bool
    /// Real-device checklist items the owner confirmed, comma-separated `PadCheckItem` raw values.
    var checklistRaw: String = ""

    init(platformIdentifier: UUID, name: String, lastSeenAt: Date = .now) {
        id = UUID()
        self.platformIdentifier = platformIdentifier
        self.name = name
        self.lastSeenAt = lastSeenAt
        featureMask = 0
        targetMask = 0
        inclineFieldObserved = false
        controlVerified = false
        isRemembered = true
    }

    var speedRange: SpeedRange? {
        guard let speedMinCenti, let speedMaxCenti, let speedStepCenti else { return nil }
        return SpeedRange(minimumCenti: speedMinCenti, maximumCenti: speedMaxCenti, incrementCenti: speedStepCenti)
    }
}

enum WalkStatus: String, Codable, CaseIterable {
    case active, paused, completed, discarded
}

enum WalkSource: String, Codable, CaseIterable {
    case ble, simulator
}

enum SyncState: String, Codable {
    case off, pending, synced, failed
}

@Model
final class WalkSession {
    var id: UUID
    var statusRaw: String
    var sourceRaw: String
    var startedAt: Date
    var endedAt: Date?
    var distanceM: Int
    var movingTimeMs: Int
    var elapsedTimeMs: Int
    var maxSpeedCenti: Int
    var avgSpeedTimeWeightedCenti: Int
    var avgSpeedFromDistanceCenti: Int
    var padAverageSpeedCenti: Int?
    var inclineSourceRaw: String
    var avgInclineDeci: Int?
    var maxInclineDeci: Int?
    /// `nil` when incline is unverified or unavailable.
    var elevationGainMm: Int?
    var elevationLossMm: Int?
    var elevationFromDevice: Bool
    /// Session delta; `nil` if Total Energy never arrived.
    var energyKcal: Int?
    var averageHeartRateBPM: Int?
    var distanceSourceRaw: String
    var deviceDistanceAtStartM: Int?
    var deviceElapsedAtStartS: Int?
    var deviceEnergyAtStartKcal: Int?
    var padName: String?
    var edited: Bool
    var notes: String
    var healthSyncRaw: String
    var healthWorkoutUUID: UUID?
    var stravaSyncRaw: String
    var stravaActivityID: String?
    /// When the walk was moved to Recently Deleted. Purged after 30 days.
    var discardedAt: Date? = nil
    /// Pauses as `start-end` epoch milliseconds, comma-separated. Health gets them as workout events.
    var pauseIntervalsRaw: String = ""
    var pad: Pad?
    @Relationship(deleteRule: .cascade, inverse: \WalkSample.session)
    var samples: [WalkSample]

    init(id: UUID = UUID(), source: WalkSource, startedAt: Date, pad: Pad? = nil) {
        self.id = id
        statusRaw = WalkStatus.active.rawValue
        sourceRaw = source.rawValue
        self.startedAt = startedAt
        distanceM = 0
        movingTimeMs = 0
        elapsedTimeMs = 0
        maxSpeedCenti = 0
        avgSpeedTimeWeightedCenti = 0
        avgSpeedFromDistanceCenti = 0
        inclineSourceRaw = InclineSource.unavailable.rawValue
        elevationFromDevice = false
        distanceSourceRaw = DistanceSource.device.rawValue
        padName = pad?.name
        edited = false
        notes = ""
        healthSyncRaw = SyncState.off.rawValue
        stravaSyncRaw = SyncState.off.rawValue
        pauseIntervalsRaw = ""
        self.pad = pad
        samples = []
    }

    var status: WalkStatus {
        get { WalkStatus(rawValue: statusRaw) ?? .completed }
        set { statusRaw = newValue.rawValue }
    }

    var source: WalkSource { WalkSource(rawValue: sourceRaw) ?? .ble }
    var inclineSource: InclineSource { InclineSource(rawValue: inclineSourceRaw) ?? .unavailable }
    var distanceSource: DistanceSource { DistanceSource(rawValue: distanceSourceRaw) ?? .device }
    var isPractice: Bool { source == .simulator }
    var healthSync: SyncState { SyncState(rawValue: healthSyncRaw) ?? .off }
    var stravaSync: SyncState { SyncState(rawValue: stravaSyncRaw) ?? .off }

    var pauseIntervals: [DateInterval] {
        get {
            pauseIntervalsRaw.split(separator: ",").compactMap { pair in
                let parts = pair.split(separator: "-").compactMap { Double($0) }
                guard parts.count == 2, parts[1] >= parts[0] else { return nil }
                return DateInterval(start: Date(timeIntervalSince1970: parts[0] / 1000), end: Date(timeIntervalSince1970: parts[1] / 1000))
            }
        }
        set {
            pauseIntervalsRaw = newValue.map {
                "\(Int($0.start.timeIntervalSince1970 * 1000))-\(Int($0.end.timeIntervalSince1970 * 1000))"
            }.joined(separator: ",")
        }
    }

    func discard() {
        status = .discarded
        discardedAt = .now
    }

    func restore() {
        status = .completed
        discardedAt = nil
    }
}

@Model
final class WalkSample {
    var monoMs: Int
    /// Wall time of the notification, for Health speed and heart-rate samples.
    var recordedAt: Date = Date.distantPast
    var speedCenti: Int?
    var distanceM: Int
    /// `nil` when the flag was clear or the value was `0x7FFF`; 0 is a real 0 %.
    var inclineDeci: Int?
    var rampAngleDeci: Int?
    /// Last successful target, or a `0x2ADA` `0x06` value.
    var commandedInclineDeci: Int?
    var heartRate: Int?
    var deviceDistanceM: Int?
    var deviceElapsedS: Int?
    /// Absolute pad counter, for the delta; not the session total.
    var deviceEnergyKcal: Int?
    var flags: Int
    var session: WalkSession?

    init(_ sample: SessionSample) {
        monoMs = sample.monoMs
        recordedAt = MonotonicClock.date(forMs: sample.monoMs)
        speedCenti = sample.speedCenti
        distanceM = sample.distanceM
        inclineDeci = sample.inclineDeci
        rampAngleDeci = sample.rampAngleDeci
        commandedInclineDeci = sample.commandedInclineDeci
        heartRate = sample.heartRateBPM
        deviceDistanceM = sample.deviceDistanceM
        deviceElapsedS = sample.deviceElapsedS
        deviceEnergyKcal = sample.deviceEnergyKcal
        flags = sample.flags
    }
}

enum DistanceUnit: String, CaseIterable, Identifiable {
    case kilometres = "km"
    case miles = "mi"

    var id: String { rawValue }
}

@Model
final class AppSettings {
    var didFinishOnboarding: Bool
    var unitRaw: String
    var autoStart: Bool
    var stopDebounceSeconds: Int
    var includePracticeWalks: Bool
    var healthEnabled: Bool
    /// Off until the bring-up passes.
    var controlEnabled: Bool
    /// At or above this, Health uses `.running`. 8.00 km/h.
    var runningSpeedCenti: Int
    var dailyGoalM: Int?
    var weeklyGoalM: Int?
    /// The Client ID of the owner's own Strava API application. The secret and
    /// the tokens live in the Keychain.
    var stravaClientID: String = ""
    var stravaAutoUpload: Bool = false

    init() {
        didFinishOnboarding = false
        unitRaw = DistanceUnit.kilometres.rawValue
        autoStart = true
        stopDebounceSeconds = 20
        includePracticeWalks = false
        healthEnabled = false
        controlEnabled = false
        runningSpeedCenti = 800
        stravaClientID = ""
        stravaAutoUpload = false
    }

    var unit: DistanceUnit {
        get { DistanceUnit(rawValue: unitRaw) ?? .kilometres }
        set { unitRaw = newValue.rawValue }
    }

    var sessionConfiguration: SessionConfiguration {
        SessionConfiguration(autoStart: autoStart, stopDebounceSeconds: stopDebounceSeconds)
    }
}
