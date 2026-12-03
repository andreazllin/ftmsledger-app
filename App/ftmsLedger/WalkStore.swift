import Foundation
import FTMSKit
import SwiftData

struct WalkTotals: Equatable {
    var todayM = 0
    var weekM = 0
    var monthM = 0
    var allTimeM = 0
}

/// SwiftData reads and writes.
@MainActor
enum WalkStore {
    /// Local day, ISO week starting Monday, local calendar month.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        calendar.locale = .current
        return calendar
    }

    static func settings(in context: ModelContext) -> AppSettings {
        if let existing = try? context.fetch(FetchDescriptor<AppSettings>()).first {
            return existing
        }
        let settings = AppSettings()
        context.insert(settings)
        try? context.save()
        return settings
    }

    static func rememberedPad(in context: ModelContext) -> Pad? {
        let descriptor = FetchDescriptor<Pad>(predicate: #Predicate { $0.isRemembered }, sortBy: [SortDescriptor(\.lastSeenAt, order: .reverse)])
        return try? context.fetch(descriptor).first
    }

    static func pad(platformIdentifier: UUID, in context: ModelContext) -> Pad? {
        let descriptor = FetchDescriptor<Pad>(predicate: #Predicate { $0.platformIdentifier == platformIdentifier })
        return try? context.fetch(descriptor).first
    }

    /// Remembers this pad and forgets every other one.
    @discardableResult
    static func remember(platformIdentifier: UUID, name: String, in context: ModelContext) -> Pad {
        let pads = (try? context.fetch(FetchDescriptor<Pad>())) ?? []
        for pad in pads { pad.isRemembered = false }
        let pad = pads.first { $0.platformIdentifier == platformIdentifier } ?? {
            let pad = Pad(platformIdentifier: platformIdentifier, name: name)
            context.insert(pad)
            return pad
        }()
        pad.name = name
        pad.isRemembered = true
        pad.lastSeenAt = .now
        try? context.save()
        return pad
    }

    static func forgetPads(in context: ModelContext) {
        for pad in (try? context.fetch(FetchDescriptor<Pad>())) ?? [] {
            pad.isRemembered = false
        }
        try? context.save()
    }

    static func sessions(in context: ModelContext) -> [WalkSession] {
        let descriptor = FetchDescriptor<WalkSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Kept walks: not discarded, and practice only when Settings includes it.
    /// The active walk counts, so the Walk hero moves during a walk.
    static func kept(_ sessions: [WalkSession], includePractice: Bool) -> [WalkSession] {
        sessions.filter { $0.status != .discarded && (includePractice || !$0.isPractice) }
    }

    static func totals(_ sessions: [WalkSession], includePractice: Bool, now: Date = .now) -> WalkTotals {
        let calendar = calendar
        let day = calendar.dateInterval(of: .day, for: now)
        let week = calendar.dateInterval(of: .weekOfYear, for: now)
        let month = calendar.dateInterval(of: .month, for: now)
        var totals = WalkTotals()
        for session in kept(sessions, includePractice: includePractice) {
            totals.allTimeM += session.distanceM
            if day?.contains(session.startedAt) == true { totals.todayM += session.distanceM }
            if week?.contains(session.startedAt) == true { totals.weekM += session.distanceM }
            if month?.contains(session.startedAt) == true { totals.monthM += session.distanceM }
        }
        return totals
    }

    /// Copies the engine's figures onto the stored session.
    static func apply(_ summary: SessionSummary, to session: WalkSession, base: ResumeBase? = nil) {
        let base = base ?? ResumeBase()
        session.distanceM = base.distanceM + summary.distanceM
        session.movingTimeMs = base.movingTimeMs + summary.movingTimeMs
        let start = base.startedAt ?? MonotonicClock.date(forMs: summary.startedAtMs)
        session.startedAt = start
        if let end = summary.endedAtMs {
            session.endedAt = MonotonicClock.date(forMs: end)
        }
        let now = MonotonicClock.date(forMs: summary.startedAtMs + summary.elapsedTimeMs)
        session.elapsedTimeMs = max(0, Int(((session.endedAt ?? now).timeIntervalSince(start) * 1000).rounded()))
        session.maxSpeedCenti = max(base.maxSpeedCenti, summary.maxSpeedCenti)
        session.avgSpeedTimeWeightedCenti = summary.avgSpeedTimeWeightedCenti
        session.avgSpeedFromDistanceCenti = session.movingTimeMs > 0 ? session.distanceM * 360_000 / session.movingTimeMs : 0
        session.padAverageSpeedCenti = summary.padAverageSpeedCenti
        session.inclineSourceRaw = summary.inclineSource.rawValue
        session.avgInclineDeci = summary.avgInclineDeci
        session.maxInclineDeci = summary.maxInclineDeci
        session.elevationGainMm = summary.elevationGainMm
        session.elevationLossMm = summary.elevationLossMm
        session.elevationFromDevice = summary.elevationFromDevice
        session.energyKcal = summary.energyKcal.map { $0 + base.energyKcal }
        session.averageHeartRateBPM = summary.averageHeartRateBPM
        session.distanceSourceRaw = summary.distanceSource.rawValue
        if base.startedAt == nil {
            session.deviceDistanceAtStartM = summary.deviceDistanceAtStartM
            session.deviceElapsedAtStartS = summary.deviceElapsedAtStartS
            session.deviceEnergyAtStartKcal = summary.deviceEnergyAtStartKcal
        }
        if summary.endedAtMs != nil {
            session.status = .completed
        } else {
            session.status = summary.phase == .paused ? .paused : .active
        }
    }

    static func append(_ samples: [SessionSample], to session: WalkSession, offsetM: Int = 0, in context: ModelContext) {
        for sample in samples {
            let row = WalkSample(sample)
            row.distanceM += offsetM
            context.insert(row)
            row.session = session
        }
    }

    static func delete(_ session: WalkSession, in context: ModelContext) {
        context.delete(session)
        try? context.save()
    }

    static func deleteAll(in context: ModelContext) {
        for session in sessions(in: context) {
            context.delete(session)
        }
        try? context.save()
    }

    /// Sessions left `active` or `paused` by a killed app.
    static func unfinished(in context: ModelContext) -> [WalkSession] {
        sessions(in: context).filter { $0.status == .active || $0.status == .paused }
    }

    /// The last moment a stored walk was known to be in progress.
    static func lastActivity(of session: WalkSession) -> Date {
        session.startedAt.addingTimeInterval(Double(session.elapsedTimeMs) / 1000)
    }

    /// Closes a walk with the metres already stored and the end at its last sample.
    static func close(_ session: WalkSession, in context: ModelContext) {
        session.endedAt = lastActivity(of: session)
        session.status = .completed
        try? context.save()
    }
}

/// What a resumed walk already had before the app was killed.
struct ResumeBase: Equatable {
    var startedAt: Date?
    var distanceM = 0
    var movingTimeMs = 0
    var energyKcal = 0
    var maxSpeedCenti = 0

    init() {}

    init(_ session: WalkSession) {
        startedAt = session.startedAt
        distanceM = session.distanceM
        movingTimeMs = session.movingTimeMs
        energyKcal = session.energyKcal ?? 0
        maxSpeedCenti = session.maxSpeedCenti
    }
}
