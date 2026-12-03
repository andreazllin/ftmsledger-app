/// Consecutive local days that contain a kept walk.
///
/// Days are integers (the app passes the ordinal day in the local calendar), so
/// this stays free of Foundation. A streak is still alive on a day that has no
/// walk yet: it counts back from yesterday until today ends.
public enum Streak {
    public static func current(days: Set<Int>, today: Int) -> Int {
        let anchor = days.contains(today) ? today : today - 1
        var count = 0
        var day = anchor
        while days.contains(day) {
            count += 1
            day -= 1
        }
        return count
    }

    public static func longest(days: Set<Int>) -> Int {
        var best = 0
        for day in days where !days.contains(day - 1) {
            var length = 1
            while days.contains(day + length) { length += 1 }
            best = max(best, length)
        }
        return best
    }
}

/// A walk short enough to ask whether it was an accidental nudge of the belt.
public enum NudgeRule {
    public static let maxDistanceM = 20
    public static let maxMovingTimeMs = 45_000

    public static func isNudge(distanceM: Int, movingTimeMs: Int) -> Bool {
        distanceM < maxDistanceM && movingTimeMs < maxMovingTimeMs
    }
}

extension SessionSummary {
    public var isAccidentalNudge: Bool {
        NudgeRule.isNudge(distanceM: distanceM, movingTimeMs: movingTimeMs)
    }
}

/// VoiceOver milestones: each whole unit walked, and the daily goal once.
/// Speed ticks are never announced.
public struct MilestoneTracker: Sendable, Equatable {
    public enum Milestone: Sendable, Equatable {
        /// The count of whole kilometres or miles in this walk.
        case wholeUnit(Int)
        case dailyGoalReached
    }

    /// 1,000,000 for kilometres, 1,609,344 for miles.
    public let unitMillimetres: Int
    public let dailyGoalM: Int?
    public let todayBeforeWalkM: Int
    private var lastUnits = 0
    private var goalAnnounced: Bool

    public init(unitMillimetres: Int = 1_000_000, dailyGoalM: Int? = nil, todayBeforeWalkM: Int = 0) {
        self.unitMillimetres = unitMillimetres
        self.dailyGoalM = dailyGoalM
        self.todayBeforeWalkM = todayBeforeWalkM
        goalAnnounced = dailyGoalM.map { todayBeforeWalkM >= $0 } ?? true
    }

    public mutating func update(walkM: Int) -> [Milestone] {
        var reached: [Milestone] = []
        let units = walkM * 1000 / unitMillimetres
        if units > lastUnits {
            lastUnits = units
            reached.append(.wholeUnit(units))
        }
        if !goalAnnounced, let goal = dailyGoalM, todayBeforeWalkM + walkM >= goal {
            goalAnnounced = true
            reached.append(.dailyGoalReached)
        }
        return reached
    }
}

/// What a completed walk contributes to Apple Health.
///
/// The session delta, never the pad's lifetime counters. Elevation only when
/// incline is `reported` or `commanded`, so an unchecked 0 % never claims a
/// flat walk.
public struct HealthWorkoutPlan: Sendable, Equatable {
    public enum Activity: String, Sendable, Equatable {
        case walking
        case running
    }

    public var activity: Activity
    public var distanceM: Int
    public var energyKcal: Int?
    public var elevationAscendedM: Double?
    public var elevationDescendedM: Double?
    public var averageInclinePercent: Double?
    public var inclineSource: InclineSource?

    /// `nil` when nothing should be written: practice walks and zero-distance walks.
    public static func make(
        isPractice: Bool,
        distanceM: Int,
        avgSpeedTimeWeightedCenti: Int,
        runningThresholdCenti: Int,
        energyKcal: Int?,
        inclineSource: InclineSource,
        avgInclineDeci: Int?,
        elevationGainMm: Int?,
        elevationLossMm: Int?
    ) -> HealthWorkoutPlan? {
        guard !isPractice, distanceM > 0 else { return nil }
        let trusted = inclineSource == .reported || inclineSource == .commanded
        return HealthWorkoutPlan(
            activity: avgSpeedTimeWeightedCenti >= runningThresholdCenti ? .running : .walking,
            distanceM: distanceM,
            energyKcal: energyKcal,
            elevationAscendedM: trusted ? elevationGainMm.map { Double($0) / 1000 } : nil,
            elevationDescendedM: trusted ? elevationLossMm.flatMap { $0 > 0 ? Double($0) / 1000 : nil } : nil,
            averageInclinePercent: trusted ? avgInclineDeci.map { Double($0) / 10 } : nil,
            inclineSource: trusted ? inclineSource : nil
        )
    }
}
