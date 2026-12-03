/// Thresholds for auto start and stop. All configurable in Settings.
public struct SessionConfiguration: Sendable, Equatable {
    /// At or above this the belt is moving. 0.4 km/h.
    public var movingThresholdCenti = 40
    /// At or below this the belt is stopped. 0.1 km/h.
    public var stoppedThresholdCenti = 10
    public var samplesToStart = 2
    /// Continuously stopped this long pauses the session.
    public var pauseDebounceMs = 20_000
    /// Still paused this long finishes it.
    public var autoFinishMs = 120_000
    public var autoStart = true
    /// `dt` is clamped to this. A longer hole does not invent distance.
    public var maxIntervalMs = 3000
    /// A status start arms the session for this long.
    public var armedStartWindowMs = 5000

    public init() {}

    public init(autoStart: Bool, stopDebounceSeconds: Int) {
        self.autoStart = autoStart
        pauseDebounceMs = max(1, stopDebounceSeconds) * 1000
    }
}

public enum SessionPhase: String, Sendable, Equatable {
    case idle
    case active
    case paused
}

public enum FinishReason: String, Sendable, Equatable {
    case manual
    case statusStop
    case safetyKey
    case autoAfterPause
}

/// Everything the UI and the store need about the open (or just finished) session.
public struct SessionSummary: Sendable, Equatable {
    public var startedAtMs: Int
    public var endedAtMs: Int?
    public var phase: SessionPhase
    public var manuallyPaused: Bool
    public var beltMoving: Bool

    public var distanceM: Int
    public var distanceSource: DistanceSource
    public var movingTimeMs: Int
    public var elapsedTimeMs: Int

    public var currentSpeedCenti: Int?
    public var maxSpeedCenti: Int
    public var avgSpeedTimeWeightedCenti: Int
    public var avgSpeedFromDistanceCenti: Int
    /// The pad's own Average Speed (flag bit 1), when it sends one.
    public var padAverageSpeedCenti: Int?

    public var inclineSource: InclineSource
    public var currentInclineDeci: Int?
    public var commandedInclineDeci: Int?
    public var avgInclineDeci: Int?
    public var maxInclineDeci: Int?
    public var elevationGainMm: Int?
    public var elevationLossMm: Int?
    public var elevationFromDevice: Bool

    /// Session delta. `nil` when Total Energy never arrived.
    public var energyKcal: Int?
    public var energyPerHourKcal: Int?
    public var energyPerMinuteKcal: Int?
    /// A rate that stays 0 for the whole session is hidden.
    public var energyRatesEverNonZero: Bool

    public var heartRateBPM: Int?
    public var averageHeartRateBPM: Int?
    public var remainingTimeS: Int?

    /// Pad counters when the session opened, so a mid-session join is visible.
    public var deviceDistanceAtStartM: Int?
    public var deviceElapsedAtStartS: Int?
    public var deviceEnergyAtStartKcal: Int?
}

/// One row worth persisting.
public struct SessionSample: Sendable, Equatable {
    public var monoMs: Int
    public var speedCenti: Int?
    public var distanceM: Int
    public var inclineDeci: Int?
    public var rampAngleDeci: Int?
    public var commandedInclineDeci: Int?
    public var heartRateBPM: Int?
    public var deviceDistanceM: Int?
    public var deviceElapsedS: Int?
    public var deviceEnergyKcal: Int?
    public var flags: Int
    public var moving: Bool

    public init(
        monoMs: Int,
        speedCenti: Int?,
        distanceM: Int,
        inclineDeci: Int?,
        rampAngleDeci: Int?,
        commandedInclineDeci: Int?,
        heartRateBPM: Int?,
        deviceDistanceM: Int?,
        deviceElapsedS: Int?,
        deviceEnergyKcal: Int?,
        flags: Int,
        moving: Bool
    ) {
        self.monoMs = monoMs
        self.speedCenti = speedCenti
        self.distanceM = distanceM
        self.inclineDeci = inclineDeci
        self.rampAngleDeci = rampAngleDeci
        self.commandedInclineDeci = commandedInclineDeci
        self.heartRateBPM = heartRateBPM
        self.deviceDistanceM = deviceDistanceM
        self.deviceElapsedS = deviceElapsedS
        self.deviceEnergyKcal = deviceEnergyKcal
        self.flags = flags
        self.moving = moving
    }

    func sameReading(as other: SessionSample) -> Bool {
        var copy = other
        copy.monoMs = monoMs
        return copy == self
    }
}

public enum SessionEvent: Sendable, Equatable {
    case opened(atMs: Int)
    case paused(atMs: Int)
    case resumed(atMs: Int)
    case finished(SessionSummary, FinishReason)
}

public struct SessionOutput: Sendable, Equatable {
    public var events: [SessionEvent] = []
    public var samples: [SessionSample] = []
    public var parseError: FTMSParseError?

    public init() {}

    mutating func append(_ other: SessionOutput) {
        events += other.events
        samples += other.samples
        parseError = other.parseError ?? parseError
    }

    public var finished: (SessionSummary, FinishReason)? {
        for case let .finished(summary, reason) in events { return (summary, reason) }
        return nil
    }
}

/// The session reducer.
///
/// It takes complete records and a monotonic timestamp and returns the next
/// state. It owns no clock, no actor, and no radio. The phone's monotonic
/// clock is the source of truth for moving and elapsed time; the pad's elapsed
/// counter is kept on samples as a cross-check only.
public struct SessionEngine: Sendable {
    public var configuration: SessionConfiguration
    public private(set) var phase: SessionPhase = .idle
    public private(set) var beltMoving = false

    /// Connection-level last values, the baselines for the next session.
    public private(set) var lastDeviceDistanceM: Int?
    public private(set) var lastDeviceEnergyKcal: Int?
    public private(set) var lastDeviceElapsedS: Int?
    private var lastPositiveElevation: Int?
    private var lastNegativeElevation: Int?
    private var lastSpeedCenti: Int?
    private var lastRecordAtMs: Int?
    private var nowMs: Int?

    private var movingRunCount = 0
    private var movingRunStartMs: Int?
    private var armedAtMs: Int?
    private var stoppedSinceMs: Int?
    private var pausedAtMs: Int?
    private var manuallyPaused = false
    private var connectionTargetInclineDeci: Int?
    public var inclineIncrementDeci: Int? {
        didSet { open?.incline.incrementDeci = inclineIncrementDeci }
    }

    private var open: OpenSession?

    struct OpenSession: Sendable {
        var startedAtMs: Int
        var distance: DistanceAccumulator
        var incline: InclineAccumulator
        var energy: CounterDelta
        var energySeen: Bool
        var positiveElevation: CounterDelta
        var negativeElevation: CounterDelta
        var movingTimeMs = 0
        var speedWeighted = 0
        var speedWeightMs = 0
        var maxSpeedCenti = 0
        var heartRateSum = 0
        var heartRateCount = 0
        var energyRatesEverNonZero = false
        var last: TreadmillData?
        var thinner = SampleThinner()
        var deviceDistanceAtStartM: Int?
        var deviceElapsedAtStartS: Int?
        var deviceEnergyAtStartKcal: Int?
    }

    public init(configuration: SessionConfiguration = SessionConfiguration()) {
        self.configuration = configuration
    }

    public var isOpen: Bool { open != nil }

    // MARK: - Inputs

    public mutating func receive(_ record: TreadmillData, atMs: Int) -> SessionOutput {
        var output = SessionOutput()
        let gap = lastRecordAtMs.map { atMs - $0 } ?? 0
        let dt = min(max(gap, 0), configuration.maxIntervalMs)
        let wasMoving = beltMoving
        nowMs = max(nowMs ?? atMs, atMs)

        if let speed = record.instantaneousSpeedCenti {
            if speed >= configuration.movingThresholdCenti {
                beltMoving = true
            } else if speed <= configuration.stoppedThresholdCenti {
                beltMoving = false
            }
        }

        if phase == .idle {
            if beltMoving {
                if movingRunCount == 0 { movingRunStartMs = atMs }
                movingRunCount += 1
            } else {
                movingRunCount = 0
                movingRunStartMs = nil
            }
            let armed = armedAtMs.map { atMs - $0 <= configuration.armedStartWindowMs } ?? false
            if beltMoving, armed || (configuration.autoStart && movingRunCount >= configuration.samplesToStart) {
                // Backdate to the first moving sample of the run, so the samples
                // needed to qualify are not lost from the walk.
                let start = armed && movingRunCount == 1 ? atMs : (movingRunStartMs ?? atMs)
                openSession(atMs: start)
                output.events.append(.opened(atMs: start))
            }
        }

        if open != nil {
            accumulate(record, dtMs: dt, gapMs: gap, intervalMoving: wasMoving && phase == .active && !manuallyPaused)
        }

        switch phase {
        case .idle:
            break
        case .active:
            if beltMoving {
                stoppedSinceMs = nil
            } else {
                if stoppedSinceMs == nil { stoppedSinceMs = atMs }
                if let since = stoppedSinceMs, atMs - since >= configuration.pauseDebounceMs {
                    pause(atMs: since, output: &output)
                }
            }
        case .paused:
            if beltMoving, !manuallyPaused {
                resume(atMs: atMs, output: &output)
            } else if !manuallyPaused, let pausedAt = pausedAtMs, atMs - pausedAt >= configuration.autoFinishMs {
                finish(.autoAfterPause, endAtMs: pausedAt, output: &output)
            }
        }

        if let distance = record.totalDistanceM { lastDeviceDistanceM = distance }
        if let energy = record.totalEnergyKcal { lastDeviceEnergyKcal = energy }
        if let elapsed = record.elapsedTimeS { lastDeviceElapsedS = elapsed }
        if let up = record.positiveElevationGainDeciM { lastPositiveElevation = up }
        if let down = record.negativeElevationGainDeciM { lastNegativeElevation = down }
        if let speed = record.instantaneousSpeedCenti { lastSpeedCenti = speed }
        lastRecordAtMs = atMs

        if var session = open {
            let sample = makeSample(record, atMs: atMs, session: session)
            output.samples += session.thinner.offer(sample)
            open = session
        }
        return output
    }

    public mutating func receive(status: MachineStatus, atMs: Int) -> SessionOutput {
        var output = SessionOutput()
        nowMs = max(nowMs ?? atMs, atMs)
        switch status {
        case .stoppedBySafetyKey:
            armedAtMs = nil
            if open != nil { finish(.safetyKey, endAtMs: atMs, output: &output) }
        case .stoppedOrPausedByUser(.stop):
            armedAtMs = nil
            if open != nil { finish(.statusStop, endAtMs: atMs, output: &output) }
        case .stoppedOrPausedByUser(.pause):
            if phase == .active { pause(atMs: atMs, output: &output) }
        case .startedOrResumedByUser:
            armedAtMs = atMs
            manuallyPaused = false
        case let .targetInclineChanged(deci):
            connectionTargetInclineDeci = deci
            open?.incline.command(deci: deci)
        default:
            break
        }
        return output
    }

    /// Records a successful Set Target Inclination indication.
    public mutating func commandedIncline(deci: Int) {
        connectionTargetInclineDeci = deci
        open?.incline.command(deci: deci)
    }

    /// Advances timers without a sample: the pause debounce, a silent link, and auto-finish.
    public mutating func tick(nowMs: Int) -> SessionOutput {
        var output = SessionOutput()
        self.nowMs = max(self.nowMs ?? nowMs, nowMs)
        switch phase {
        case .idle:
            break
        case .active:
            if let since = stoppedSinceMs, nowMs - since >= configuration.pauseDebounceMs {
                pause(atMs: since, output: &output)
            } else if let last = lastRecordAtMs, nowMs - last >= configuration.pauseDebounceMs {
                // The link went quiet. The belt may still be moving, but nothing is being counted.
                beltMoving = false
                pause(atMs: last, output: &output)
            }
        case .paused:
            if !manuallyPaused, let pausedAt = pausedAtMs, nowMs - pausedAt >= configuration.autoFinishMs {
                finish(.autoAfterPause, endAtMs: pausedAt, output: &output)
            }
        }
        return output
    }

    public mutating func manualStart(atMs: Int) -> SessionOutput {
        var output = SessionOutput()
        nowMs = max(nowMs ?? atMs, atMs)
        switch phase {
        case .idle:
            openSession(atMs: atMs)
            stoppedSinceMs = beltMoving ? nil : atMs
            output.events.append(.opened(atMs: atMs))
        case .paused:
            resume(atMs: atMs, output: &output)
        case .active:
            break
        }
        return output
    }

    public mutating func manualPause(atMs: Int) -> SessionOutput {
        var output = SessionOutput()
        guard phase == .active else { return output }
        pause(atMs: atMs, output: &output)
        manuallyPaused = true
        return output
    }

    public mutating func manualResume(atMs: Int) -> SessionOutput {
        var output = SessionOutput()
        guard phase == .paused else { return output }
        resume(atMs: atMs, output: &output)
        return output
    }

    public mutating func manualStop(atMs: Int) -> SessionOutput {
        var output = SessionOutput()
        guard open != nil else { return output }
        finish(.manual, endAtMs: atMs, output: &output)
        return output
    }

    /// The link dropped. The session stays open; the counters keep their
    /// baselines, so a reconnect neither doubles nor loses metres.
    public mutating func connectionLost(atMs: Int) {
        nowMs = max(nowMs ?? atMs, atMs)
        armedAtMs = nil
        movingRunCount = 0
        movingRunStartMs = nil
    }

    // MARK: - Snapshot

    public var summary: SessionSummary? {
        guard let open else { return nil }
        return summary(of: open, endedAtMs: nil)
    }

    // MARK: - Transitions

    private mutating func openSession(atMs: Int) {
        let incline = InclineAccumulator(incrementDeci: inclineIncrementDeci, commandedDeci: connectionTargetInclineDeci)
        open = OpenSession(
            startedAtMs: atMs,
            distance: DistanceAccumulator(baselineM: lastDeviceDistanceM, speedCenti: lastSpeedCenti ?? 0),
            incline: incline,
            energy: CounterDelta(baseline: lastDeviceEnergyKcal, maxStep: 50),
            energySeen: lastDeviceEnergyKcal != nil,
            positiveElevation: CounterDelta(baseline: lastPositiveElevation, maxStep: 500),
            negativeElevation: CounterDelta(baseline: lastNegativeElevation, maxStep: 500),
            deviceDistanceAtStartM: lastDeviceDistanceM,
            deviceElapsedAtStartS: lastDeviceElapsedS,
            deviceEnergyAtStartKcal: lastDeviceEnergyKcal
        )
        phase = .active
        armedAtMs = nil
        manuallyPaused = false
        pausedAtMs = nil
        stoppedSinceMs = nil
    }

    private mutating func accumulate(_ record: TreadmillData, dtMs: Int, gapMs: Int, intervalMoving: Bool) {
        guard var session = open else { return }
        let speed = record.instantaneousSpeedCenti
        if phase == .paused {
            session.distance.rebaseline(deviceM: record.totalDistanceM, speedCenti: speed)
            session.energy.rebaseline(record.totalEnergyKcal)
            session.positiveElevation.rebaseline(record.positiveElevationGainDeciM)
            session.negativeElevation.rebaseline(record.negativeElevationGainDeciM)
            session.incline.observe(
                fieldPresent: record.inclinationFieldPresent,
                reportedDeci: record.inclinationDeci,
                movingDtMs: 0,
                distanceMm: 0
            )
        } else {
            let before = session.distance.totalMm
            session.distance.add(deviceM: record.totalDistanceM, speedCenti: speed, dtMs: dtMs, gapMs: gapMs)
            let covered = session.distance.totalMm - before
            let movingDt = intervalMoving ? dtMs : 0
            if intervalMoving {
                session.movingTimeMs += dtMs
                session.speedWeighted += (lastSpeedCenti ?? speed ?? 0) * dtMs
                session.speedWeightMs += dtMs
            }
            session.incline.observe(
                fieldPresent: record.inclinationFieldPresent,
                reportedDeci: record.inclinationDeci,
                movingDtMs: movingDt,
                distanceMm: intervalMoving ? covered : 0
            )
            session.energy.observe(record.totalEnergyKcal)
            session.positiveElevation.observe(record.positiveElevationGainDeciM)
            session.negativeElevation.observe(record.negativeElevationGainDeciM)
        }
        if record.totalEnergyKcal != nil { session.energySeen = true }
        if (record.energyPerHourKcal ?? 0) > 0 || (record.energyPerMinuteKcal ?? 0) > 0 {
            session.energyRatesEverNonZero = true
        }
        if let speed { session.maxSpeedCenti = max(session.maxSpeedCenti, speed) }
        if let heartRate = record.heartRateBPM, heartRate > 0 {
            session.heartRateSum += heartRate
            session.heartRateCount += 1
        }
        session.last = record
        open = session
    }

    private mutating func pause(atMs: Int, output: inout SessionOutput) {
        guard phase == .active else { return }
        phase = .paused
        pausedAtMs = atMs
        output.events.append(.paused(atMs: atMs))
    }

    private mutating func resume(atMs: Int, output: inout SessionOutput) {
        guard phase == .paused else { return }
        phase = .active
        manuallyPaused = false
        pausedAtMs = nil
        stoppedSinceMs = beltMoving ? nil : atMs
        output.events.append(.resumed(atMs: atMs))
    }

    private mutating func finish(_ reason: FinishReason, endAtMs: Int, output: inout SessionOutput) {
        guard var session = open else { return }
        session.distance.settle()
        output.samples += session.thinner.flush()
        let summary = summary(of: session, endedAtMs: max(endAtMs, session.startedAtMs))
        output.events.append(.finished(summary, reason))
        open = nil
        phase = .idle
        manuallyPaused = false
        pausedAtMs = nil
        stoppedSinceMs = nil
        armedAtMs = nil
        movingRunCount = 0
        movingRunStartMs = nil
    }

    private func summary(of session: OpenSession, endedAtMs: Int?) -> SessionSummary {
        let end = endedAtMs ?? max(nowMs ?? session.startedAtMs, lastRecordAtMs ?? session.startedAtMs)
        let elapsed = max(0, end - session.startedAtMs)
        let metres = session.distance.metres
        let timeWeighted = session.speedWeightMs > 0 ? session.speedWeighted / session.speedWeightMs : 0
        let fromDistance = session.movingTimeMs > 0 ? metres * 360_000 / session.movingTimeMs : 0
        let deviceElevation = session.positiveElevation.seen && (session.incline.source == .reported || session.incline.source == .commanded)
        let last = session.last
        return SessionSummary(
            startedAtMs: session.startedAtMs,
            endedAtMs: endedAtMs,
            phase: phase,
            manuallyPaused: manuallyPaused,
            beltMoving: beltMoving,
            distanceM: metres,
            distanceSource: session.distance.source,
            movingTimeMs: session.movingTimeMs,
            elapsedTimeMs: elapsed,
            currentSpeedCenti: last?.instantaneousSpeedCenti ?? lastSpeedCenti,
            maxSpeedCenti: session.maxSpeedCenti,
            avgSpeedTimeWeightedCenti: timeWeighted,
            avgSpeedFromDistanceCenti: fromDistance,
            padAverageSpeedCenti: last?.averageSpeedCenti,
            inclineSource: session.incline.source,
            currentInclineDeci: session.incline.heldReportedDeci,
            commandedInclineDeci: session.incline.commandedDeci,
            avgInclineDeci: session.incline.averageDeci,
            maxInclineDeci: session.incline.maxDeci,
            elevationGainMm: deviceElevation ? session.positiveElevation.total * 100 : session.incline.elevationGainMm,
            elevationLossMm: deviceElevation ? session.negativeElevation.total * 100 : session.incline.elevationLossMm,
            elevationFromDevice: deviceElevation,
            energyKcal: session.energySeen ? session.energy.total : nil,
            energyPerHourKcal: last?.energyPerHourKcal,
            energyPerMinuteKcal: last?.energyPerMinuteKcal,
            energyRatesEverNonZero: session.energyRatesEverNonZero,
            heartRateBPM: last?.heartRateBPM,
            averageHeartRateBPM: session.heartRateCount > 0 ? session.heartRateSum / session.heartRateCount : nil,
            remainingTimeS: last?.remainingTimeS,
            deviceDistanceAtStartM: session.deviceDistanceAtStartM,
            deviceElapsedAtStartS: session.deviceElapsedAtStartS,
            deviceEnergyAtStartKcal: session.deviceEnergyAtStartKcal
        )
    }

    private func makeSample(_ record: TreadmillData, atMs: Int, session: OpenSession) -> SessionSample {
        SessionSample(
            monoMs: atMs,
            speedCenti: record.instantaneousSpeedCenti,
            distanceM: session.distance.metres,
            inclineDeci: record.inclinationDeci,
            rampAngleDeci: record.rampAngleDeci,
            commandedInclineDeci: session.incline.commandedDeci,
            heartRateBPM: record.heartRateBPM,
            deviceDistanceM: record.totalDistanceM,
            deviceElapsedS: record.elapsedTimeS,
            deviceEnergyKcal: record.totalEnergyKcal,
            flags: Int(record.flags.rawValue),
            moving: beltMoving
        )
    }
}

/// One stored sample per second of phone time (the last notification in that
/// second), plus an extra sample whenever speed moves by 0.1 km/h or more,
/// incline or the commanded target changes, or the belt starts or stops.
/// Notifications that change nothing are not stored.
public struct SampleThinner: Sendable, Equatable {
    private var pending: SessionSample?
    private var lastSeen: SessionSample?
    private var lastStored: SessionSample?

    public init() {}

    public mutating func offer(_ sample: SessionSample) -> [SessionSample] {
        var stored: [SessionSample] = []
        defer { lastSeen = sample }

        if let held = pending, held.monoMs / 1000 != sample.monoMs / 1000 {
            stored.append(held)
            lastStored = held
            pending = nil
        }
        if let reference = pending ?? lastStored, sample.sameReading(as: reference) {
            return stored
        }

        var significant = lastSeen == nil
        if let previous = lastSeen {
            let speedChange = abs((sample.speedCenti ?? 0) - (previous.speedCenti ?? 0)) >= 10
            significant = speedChange
                || sample.inclineDeci != previous.inclineDeci
                || sample.commandedInclineDeci != previous.commandedInclineDeci
                || sample.moving != previous.moving
        }
        if significant {
            if let held = pending { stored.append(held) }
            stored.append(sample)
            lastStored = sample
            pending = nil
        } else {
            pending = sample
        }
        return stored
    }

    public mutating func flush() -> [SessionSample] {
        defer { pending = nil }
        guard let held = pending else { return [] }
        lastStored = held
        return [held]
    }
}

/// Bytes in, session events out: the parser, split-record reassembly, and the
/// engine, wired the way `PadCentral` and the replay both use them.
public struct FTMSPipeline: Sendable {
    public var engine: SessionEngine
    public private(set) var assembler = TreadmillRecordAssembler()
    public private(set) var lockedPaceWidth: PaceWidth?
    public private(set) var lastRecord: TreadmillData?
    public private(set) var inclineFieldObserved = false
    public private(set) var parseErrorCount = 0
    public private(set) var lastBadPayload: [UInt8]?

    public init(configuration: SessionConfiguration = SessionConfiguration()) {
        engine = SessionEngine(configuration: configuration)
    }

    public mutating func treadmillData(_ bytes: [UInt8], atMs: Int) -> SessionOutput {
        var output = SessionOutput()
        let parsed: TreadmillData
        do {
            parsed = try TreadmillDataParser.parse(bytes, lockedPaceWidth: lockedPaceWidth)
        } catch {
            parseErrorCount += 1
            lastBadPayload = bytes
            output.parseError = error
            return output
        }
        if let width = parsed.paceWidth, lockedPaceWidth == nil {
            lockedPaceWidth = width
        }
        for complete in assembler.flush(nowMs: atMs) + assembler.accept(parsed, atMs: atMs) {
            output.append(deliver(complete))
        }
        return output
    }

    public mutating func machineStatus(_ bytes: [UInt8], atMs: Int) -> SessionOutput {
        guard let status = try? MachineStatus.parse(bytes) else { return SessionOutput() }
        return engine.receive(status: status, atMs: atMs)
    }

    public mutating func tick(nowMs: Int) -> SessionOutput {
        var output = SessionOutput()
        for complete in assembler.flush(nowMs: nowMs) {
            output.append(deliver(complete))
        }
        output.append(engine.tick(nowMs: nowMs))
        return output
    }

    public mutating func connectionLost(atMs: Int) -> SessionOutput {
        var output = SessionOutput()
        for complete in assembler.finish() {
            output.append(deliver(complete))
        }
        engine.connectionLost(atMs: atMs)
        assembler = TreadmillRecordAssembler(holdsRecords: assembler.holdsRecords)
        return output
    }

    private mutating func deliver(_ complete: TimedRecord) -> SessionOutput {
        lastRecord = complete.record
        if complete.record.inclinationFieldPresent { inclineFieldObserved = true }
        return engine.receive(complete.record, atMs: complete.atMs)
    }
}
