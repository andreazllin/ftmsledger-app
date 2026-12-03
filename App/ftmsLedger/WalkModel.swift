import FTMSKit
import Observation
import SwiftData
import SwiftUI

/// Owns the transport, the FTMSKit pipeline, and the walk being written.
///
/// Bytes come in from `PadTransport`, go through `FTMSPipeline`, and the
/// engine's output is mapped onto SwiftData here. The control point is written
/// only through `BeltController`, only when the owner turned control on, and
/// never by a practice replay.
@MainActor
@Observable
final class WalkModel {
    private(set) var linkState: PadLinkState = .idle
    private(set) var discovered: [DiscoveredPad] = []
    private(set) var summary: SessionSummary?
    private(set) var connectedPadName: String?
    private(set) var speedRange: SpeedRange?
    private(set) var inclinationRange: InclinationRange?
    private(set) var inclineFieldObserved = false
    private(set) var rejectedServiceUUIDs: [String]?
    /// The practice replay's title, while one runs.
    private(set) var practiceTitle: String?
    /// Changes every time a walk is saved; drives `.sensoryFeedback(.success, trigger:)`.
    private(set) var savedCount = 0
    private(set) var lastSavedDistanceM: Int?
    /// A walk left open by a killed app, within the 15-minute resume window.
    var resumable: WalkSession?
    /// A just-saved walk short enough to be an accidental nudge.
    var pendingNudge: WalkSession?

    // Belt control
    private(set) var belt = BeltController()
    /// Last control outcome, shown as a banner.
    var beltMessage: String?
    /// The first Start of a connection waits for this confirmation.
    var confirmingStart = false
    private(set) var lastCommandedSpeedCenti: Int?
    private(set) var lastCommandedInclineDeci: Int?
    /// A present range characteristic failed to read after a retry.
    private(set) var rangeReadFailed = false

    // Pad check and bring-up
    private(set) var diagnostics = PadDiagnostics()
    private(set) var lastRecord: TreadmillData?
    private(set) var controlLog: [ControlLogEntry] = []
    /// The guided control bring-up is running; control is live for its steps only.
    private(set) var bringUpActive = false
    /// Lines captured while recording, `nil` when not recording.
    private(set) var recording: [CaptureLine]?
    private(set) var recordingStartedAt: Date?

    let health = HealthWriter()
    let strava = StravaClient()
    var stravaError: String?

    var isPracticing: Bool { practiceTitle != nil }
    var isWalking: Bool { summary != nil }
    var controlAvailable: Bool { belt.enabled && belt.connected && !isPracticing }

    private let live: PadTransport
    private let replaySpeed: Double
    private var practice: ReplayPadTransport?
    private var pipeline = FTMSPipeline()
    private var context: ModelContext?
    private var activeSession: WalkSession?
    private var resumeBase: ResumeBase?
    private var pendingResume: WalkSession?
    private var ticker: Task<Void, Never>?
    private var reconnectingSince: Date?
    private var lastSaveMs = 0
    private var pausedAt: Date?
    private var milestones: MilestoneTracker?
    private let liveActivity = WalkActivityController()

    init(transport: PadTransport, replaySpeed: Double = 1) {
        live = transport
        self.replaySpeed = replaySpeed
        live.onEvent = { [weak self] event in self?.handle(event, fromPractice: false) }
    }

    // MARK: - Lifecycle

    func bind(_ context: ModelContext) {
        guard self.context == nil else { return }
        self.context = context
        pipeline = FTMSPipeline(configuration: settings.sessionConfiguration)
        belt.enabled = settings.controlEnabled
        recoverUnfinished()
        purgeDiscarded()
        startTicker()
        WidgetPublisher.publish(context, walking: false, force: true)
    }

    /// Settings from the store; a detached default before `bind` (previews).
    private var settings: AppSettings {
        context.map { WalkStore.settings(in: $0) } ?? AppSettings()
    }

    /// After onboarding: reconnect to the remembered pad.
    func start() {
        guard let context, let pad = WalkStore.rememberedPad(in: context) else { return }
        live.activate()
        live.reconnect(id: pad.platformIdentifier, name: pad.name)
    }

    func settingsChanged() {
        guard context != nil else { return }
        pipeline.engine.configuration = settings.sessionConfiguration
        let wanted = settings.controlEnabled
        if wanted != belt.enabled {
            belt.enabled = wanted
            if !isPracticing { live.setControlIndications(wanted) }
            if !wanted { beltMessage = nil }
        }
        if let context { WidgetPublisher.publish(context, walking: isWalking, force: true) }
    }

    // MARK: - Finding a pad

    func activateBluetooth() {
        live.activate()
    }

    func startScan(showAll: Bool = false) {
        discovered = []
        live.startScan(showAll: showAll)
    }

    func stopScan() {
        live.stopScan()
    }

    func choose(_ pad: DiscoveredPad) {
        guard let context else { return }
        rejectedServiceUUIDs = nil
        WalkStore.remember(platformIdentifier: pad.id, name: pad.name, in: context)
        live.connect(pad.id)
    }

    func forgetPad() {
        guard let context else { return }
        live.disconnect()
        WalkStore.forgetPads(in: context)
        connectedPadName = nil
    }

    // MARK: - Practice

    func startPractice(_ scenario: SimulatorScenario) {
        startReplay(ReplayPadTransport(scenario: scenario, speed: replaySpeed))
    }

    /// Replays a pad recording as a practice walk.
    func startPractice(recording url: URL) {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let events = CaptureFile.events(CaptureFile.parse(text))
        guard !events.isEmpty else {
            beltMessage = "That recording has no Treadmill Data to replay."
            return
        }
        startReplay(ReplayPadTransport(events: events, title: url.deletingPathExtension().lastPathComponent, speed: replaySpeed))
    }

    private func startReplay(_ transport: ReplayPadTransport) {
        if recording != nil { stopRecording() }
        stopPractice()
        if activeSession != nil, !isPracticing { stop() }
        if bringUpActive { endBringUp() }
        live.disconnect()
        resetPipeline()
        practiceTitle = transport.title
        transport.onEvent = { [weak self] event in self?.handle(event, fromPractice: true) }
        practice = transport
        transport.connect(ReplayPadTransport.padIdentifier)
    }

    func stopPractice() {
        guard let practice else { return }
        if activeSession != nil { apply(pipeline.engine.manualStop(atMs: practice.virtualNowMs)) }
        practice.onEvent = nil
        practice.disconnect()
        endPractice()
    }

    private func endPractice() {
        practice = nil
        practiceTitle = nil
        connectedPadName = nil
        linkState = .idle
        resetPipeline()
        start()
    }

    // MARK: - Session controls
    //
    // These pause and stop the walk. With belt control on, they also ask the
    // belt to do the same, so one Stop ends the walk and stops the belt.

    func startManually() {
        apply(pipeline.engine.manualStart(atMs: nowMs))
    }

    func pause() {
        apply(pipeline.engine.manualPause(atMs: nowMs))
        if controlAvailable { send(.pause) }
    }

    func resume() {
        apply(pipeline.engine.manualResume(atMs: nowMs))
        if controlAvailable { send(.start) }
    }

    func stop() {
        if controlAvailable { send(.stop) }
        apply(pipeline.engine.manualStop(atMs: nowMs))
    }

    /// Keep the walk the killed app left behind, and add the next metres to it.
    func resumeUnfinished() {
        pendingResume = resumable
        resumable = nil
    }

    func closeUnfinished() {
        if let resumable, let context { WalkStore.close(resumable, in: context) }
        resumable = nil
    }

    func keepNudge() {
        pendingNudge = nil
    }

    func discardNudge() {
        pendingNudge?.discard()
        pendingNudge = nil
        try? context?.save()
        if let context { WidgetPublisher.publish(context, walking: false, force: true) }
    }

    // MARK: - Belt control

    func beltStart(confirmed: Bool = false) { send(.start, confirmed: confirmed) }
    func beltPause() { send(.pause) }
    func beltStop() { send(.stop) }
    func beltSetSpeed(centi: Int) { send(.setSpeed(centi: centi)) }
    func beltSetIncline(deci: Int) { send(.setIncline(deci: deci)) }

    /// Clears the "belt may still be moving" banner after a disconnect.
    func acknowledgeBeltWarning() { belt.acknowledgeBeltWarning() }

    /// Uses the published Y5 limits after a range read failed twice, labelled as such.
    func usePublishedY5Ranges() {
        if belt.speedRange == nil { belt.speedRange = .publishedY5 }
        if belt.inclinationRange == nil { belt.inclinationRange = .publishedY5 }
        speedRange = belt.speedRange
        inclinationRange = belt.inclinationRange
    }

    private func send(_ command: BeltCommand, confirmed: Bool = false) {
        guard !isPracticing else { return }
        switch belt.send(command, confirmed: confirmed, atMs: MonotonicClock.nowMs()) {
        case let .write(bytes):
            writeControl(bytes, meaning: Self.describe(command))
        case .needsConfirmation:
            confirmingStart = true
        case .queued:
            beltMessage = "Stop will be sent as soon as the pad answers."
        case let .refused(reason):
            beltMessage = Self.describe(reason)
        }
    }

    private func handleBelt(_ events: [BeltController.Event], next: [UInt8]?) {
        for event in events {
            switch event {
            case .permissionGranted:
                break
            case .permissionRefused:
                beltMessage = "The pad did not give control to the phone. Use the remote."
            case let .succeeded(command):
                beltMessage = nil
                switch command {
                case let .setIncline(deci):
                    lastCommandedInclineDeci = deci
                    pipeline.engine.commandedIncline(deci: deci)
                case let .setSpeed(centi):
                    lastCommandedSpeedCenti = centi
                default:
                    break
                }
            case let .failed(command, code):
                beltMessage = "The pad refused \(Self.describe(command)) (\(Self.describe(code)))."
            case let .timedOut(command):
                beltMessage = "No answer from the pad to \(command.map(Self.describe) ?? "the control request") within 3 seconds."
            case .permissionLost:
                beltMessage = "The pad took control back. The next command asks for it again."
            }
        }
        for event in events {
            logControl("← \(Self.describe(event))")
        }
        if let next { writeControl(next, meaning: "Stop") }
    }

    private func writeControl(_ bytes: [UInt8], meaning: String) {
        logControl("→ \(meaning): \(Hex.string(bytes))")
        capture(">" + FTMSUUID.controlPoint, bytes)
        live.writeControlPoint(bytes)
    }

    private func logControl(_ text: String) {
        controlLog.insert(ControlLogEntry(date: .now, text: text), at: 0)
        if controlLog.count > 100 { controlLog.removeLast() }
    }

    // MARK: - Control bring-up (PLAN.md 13.5)

    /// Turns control on for the guided steps only, and enables indications.
    func beginBringUp() {
        guard !isPracticing else { return }
        bringUpActive = true
        belt.enabled = true
        live.setControlIndications(true)
        logControl("Bring-up started. Indications requested on 0x2AD9.")
    }

    func endBringUp() {
        guard bringUpActive else { return }
        bringUpActive = false
        belt.enabled = settings.controlEnabled
        if !belt.enabled { live.setControlIndications(false) }
        logControl("Bring-up ended.")
    }

    func bringUpRequestControl() {
        switch belt.requestControl(atMs: MonotonicClock.nowMs()) {
        case let .write(bytes): writeControl(bytes, meaning: "Request Control")
        case let .refused(reason): beltMessage = Self.describe(reason)
        default: break
        }
    }

    /// Records the checklist result on the pad. Belt Control in Settings stays
    /// unavailable until this is true.
    func markControlVerified(_ verified: Bool) {
        currentPad?.controlVerified = verified
        if !verified, settings.controlEnabled {
            settings.controlEnabled = false
            settingsChanged()
        }
        logControl(verified ? "Checklist passed on this pad." : "Checklist reset on this pad.")
        try? context?.save()
    }

    // MARK: - Recording

    func startRecording() {
        guard !isPracticing else { return }
        recording = []
        recordingStartedAt = .now
        // The one-off reads, so a recording stands on its own.
        let now = Recordings.msOfDay(.now)
        for (uuid, bytes) in [
            (FTMSUUID.fitnessMachineFeature, diagnostics.featureBytes),
            (FTMSUUID.supportedSpeedRange, diagnostics.speedRangeBytes),
            (FTMSUUID.supportedInclinationRange, diagnostics.inclinationRangeBytes),
        ] {
            if let bytes { recording?.append(CaptureLine(msOfDay: now, characteristic: uuid, bytes: bytes)) }
        }
    }

    /// Saves the recording to Documents/Recordings and returns its file.
    @discardableResult
    func stopRecording() -> URL? {
        guard let lines = recording else { return nil }
        recording = nil
        let pad = currentPad
        var header = [
            "ftmsLedger pad recording, \(Date.now.formatted(date: .complete, time: .standard))",
            "pad: \(pad?.name ?? connectedPadName ?? "unknown")",
        ]
        for (key, label) in [(FTMSUUID.manufacturerName, "manufacturer"), (FTMSUUID.modelNumber, "model"), (FTMSUUID.firmwareRevision, "firmware")] {
            if let value = diagnostics.deviceInformation[key] { header.append("\(label): \(value)") }
        }
        header.append("Lines: phone time, characteristic, value. '>' marks a write the phone sent.")
        return Recordings.save(lines, header: header, date: recordingStartedAt ?? .now)
    }

    private func capture(_ characteristic: String, _ bytes: [UInt8]) {
        guard recording != nil else { return }
        recording?.append(CaptureLine(msOfDay: Recordings.msOfDay(.now), characteristic: characteristic, bytes: bytes))
    }

    // MARK: - Events

    private var nowMs: Int { practice?.virtualNowMs ?? MonotonicClock.nowMs() }

    private func handle(_ event: PadEvent, fromPractice: Bool) {
        // While practising, the live link is closed; stray events are ignored.
        guard fromPractice == isPracticing else { return }
        switch event {
        case let .state(state):
            linkState = state
            reconnectingSince = state == .reconnecting ? (reconnectingSince ?? .now) : nil
        case let .discovered(pads):
            discovered = pads
        case let .connected(id, name):
            connectedPadName = name
            rejectedServiceUUIDs = nil
            diagnostics = PadDiagnostics()
            lastRecord = nil
            if !fromPractice, let context {
                let pad = WalkStore.pad(platformIdentifier: id, in: context) ?? WalkStore.remember(platformIdentifier: id, name: name, in: context)
                pad.lastSeenAt = .now
                if let step = pad.inclineStepDeci { pipeline.engine.inclineIncrementDeci = step }
                speedRange = pad.speedRange
                belt.didConnect()
                belt.enabled = settings.controlEnabled
                belt.speedRange = pad.speedRange
                if let min = pad.inclineMinDeci, let max = pad.inclineMaxDeci, let step = pad.inclineStepDeci {
                    belt.inclinationRange = InclinationRange(minimumDeci: min, maximumDeci: max, incrementDeci: step)
                    inclinationRange = belt.inclinationRange
                }
                if pad.featureMask != 0 || pad.targetMask != 0 {
                    belt.features = FitnessMachineFeatures(machine: UInt32(pad.featureMask), target: UInt32(pad.targetMask))
                }
                // Indications on 0x2AD9 before the first write; nothing is sent here.
                if bringUpActive { belt.enabled = true }
                live.setControlIndications(belt.enabled)
            }
        case let .treadmillData(bytes, atMs):
            let output = pipeline.treadmillData(bytes, atMs: atMs)
            capture(FTMSUUID.treadmillData, bytes)
            diagnostics.notificationCount += 1
            diagnostics.lastTreadmillBytes = bytes
            if output.parseError != nil {
                diagnostics.parseErrorCount += 1
                diagnostics.lastBadPayload = bytes
            } else {
                lastRecord = pipeline.lastRecord
                diagnostics.noteIncline(pipeline.lastRecord?.inclinationDeci)
            }
            if pipeline.inclineFieldObserved, !inclineFieldObserved {
                inclineFieldObserved = true
                if !fromPractice { currentPad?.inclineFieldObserved = true }
            }
            if let width = pipeline.lockedPaceWidth, !fromPractice { currentPad?.paceWidth = width.rawValue }
            apply(output)
        case let .machineStatus(bytes, atMs):
            capture(FTMSUUID.machineStatus, bytes)
            diagnostics.noteStatus(bytes)
            if let status = try? MachineStatus.parse(bytes) {
                handleBelt(belt.machineStatus(status), next: nil)
            }
            apply(pipeline.machineStatus(bytes, atMs: atMs))
        case let .trainingStatus(bytes, _):
            // Shown in the pad check. Training Status never opens a session by itself.
            capture(FTMSUUID.trainingStatus, bytes)
            diagnostics.trainingStatus = try? TrainingStatus.parse(bytes)
        case let .feature(bytes):
            diagnostics.featureBytes = bytes
            capture(FTMSUUID.fitnessMachineFeature, bytes)
            if let features = try? FitnessMachineFeatures.parse(bytes) {
                belt.features = features
                currentPad?.featureMask = Int(features.machine)
                currentPad?.targetMask = Int(features.target)
            }
        case let .speedRange(bytes):
            diagnostics.speedRangeBytes = bytes
            capture(FTMSUUID.supportedSpeedRange, bytes)
            if let range = try? SpeedRange.parse(bytes) {
                speedRange = range
                belt.speedRange = range
                currentPad?.speedMinCenti = range.minimumCenti
                currentPad?.speedMaxCenti = range.maximumCenti
                currentPad?.speedStepCenti = range.incrementCenti
            }
        case let .inclinationRange(bytes):
            diagnostics.inclinationRangeBytes = bytes
            capture(FTMSUUID.supportedInclinationRange, bytes)
            if let range = try? InclinationRange.parse(bytes) {
                inclinationRange = range
                belt.inclinationRange = range
                pipeline.engine.inclineIncrementDeci = range.incrementDeci
                currentPad?.inclineMinDeci = range.minimumDeci
                currentPad?.inclineMaxDeci = range.maximumDeci
                currentPad?.inclineStepDeci = range.incrementDeci
            }
        case let .rangeReadFailed(characteristic):
            diagnostics.rangeReadFailed.insert(characteristic)
            rangeReadFailed = true
            beltMessage = "The pad did not report its speed or incline range. Control stays off until it does, unless you use the Y5 listing's limits."
        case let .deviceInformation(characteristic, value):
            diagnostics.deviceInformation[characteristic] = value
            capture(characteristic, Array(value.utf8))
            guard let pad = currentPad else { break }
            switch characteristic {
            case FTMSUUID.manufacturerName: pad.manufacturer = value
            case FTMSUUID.modelNumber: pad.modelNumber = value
            case FTMSUUID.serialNumber: pad.serialNumber = value
            case FTMSUUID.firmwareRevision: pad.firmwareRevision = value
            case FTMSUUID.hardwareRevision: pad.hardwareRevision = value
            case FTMSUUID.softwareRevision: pad.softwareRevision = value
            default: break
            }
        case let .rejected(serviceUUIDs):
            rejectedServiceUUIDs = serviceUUIDs
            if let context, let pad = WalkStore.rememberedPad(in: context) {
                pad.rejectedServiceUUIDs = serviceUUIDs.joined(separator: ",")
                pad.isRemembered = false
            }
        case let .disconnected(atMs, _):
            if !fromPractice {
                // Permission ends with the link. Nothing is sent when it returns.
                belt.didDisconnect(beltWasMoving: pipeline.engine.beltMoving)
            }
            apply(pipeline.connectionLost(atMs: atMs))
        case let .replayFinished(atMs):
            apply(pipeline.engine.manualStop(atMs: atMs))
            if fromPractice {
                practice?.onEvent = nil
                endPractice()
            }
        case let .controlIndications(enabled):
            belt.indicationsChanged(enabled: enabled)
            logControl(enabled ? "Indications on 0x2AD9 are on." : "Indications on 0x2AD9 are off.")
        case let .controlPointIndication(bytes, atMs):
            capture(FTMSUUID.controlPoint, bytes)
            logControl("← indication \(Hex.string(bytes))")
            let (events, next) = belt.receive(indication: bytes, atMs: atMs)
            handleBelt(events, next: next)
        case let .controlWriteFailed(message):
            logControl("Write failed: \(message)")
            beltMessage = "The write to the pad failed: \(message)"
        }
        try? context?.save()
    }

    private var currentPad: Pad? {
        guard !isPracticing, let context else { return nil }
        return WalkStore.rememberedPad(in: context)
    }

    private func apply(_ output: SessionOutput) {
        guard let context else { return }
        for event in output.events {
            switch event {
            case let .opened(atMs):
                openWalk(atMs: atMs, in: context)
            case let .paused(atMs):
                pausedAt = MonotonicClock.date(forMs: atMs)
            case let .resumed(atMs):
                if let start = pausedAt, let session = activeSession {
                    session.pauseIntervals.append(DateInterval(start: start, end: max(start, MonotonicClock.date(forMs: atMs))))
                }
                pausedAt = nil
            case let .finished(final, _):
                finishWalk(final, samples: output.samples, in: context)
                return
            }
        }
        if let session = activeSession {
            WalkStore.append(output.samples, to: session, offsetM: resumeBase?.distanceM ?? 0, in: context)
        }
        refresh()
    }

    private func openWalk(atMs: Int, in context: ModelContext) {
        let startDate = MonotonicClock.date(forMs: atMs)
        if let previous = pendingResume, !isPracticing,
           startDate.timeIntervalSince(WalkStore.lastActivity(of: previous)) <= 15 * 60 {
            activeSession = previous
            resumeBase = ResumeBase(previous)
        } else {
            if let previous = pendingResume { WalkStore.close(previous, in: context) }
            // A replay standing in for the central (`-replay`) is practice too.
            let simulated = isPracticing || live is ReplayPadTransport
            let session = WalkSession(source: simulated ? .simulator : .ble, startedAt: startDate, pad: currentPad)
            if isPracticing { session.padName = "Practice: \(practiceTitle ?? "")" }
            context.insert(session)
            activeSession = session
            resumeBase = nil
        }
        pendingResume = nil
        pausedAt = nil

        let unit = settings.unit
        let kept = WalkStore.kept(WalkStore.sessions(in: context), includePractice: settings.includePracticeWalks)
        let todayBefore = WalkStore.totals(kept.filter { $0 !== activeSession }, includePractice: true).todayM
        milestones = MilestoneTracker(
            unitMillimetres: unit == .kilometres ? 1_000_000 : 1_609_344,
            dailyGoalM: settings.dailyGoalM,
            todayBeforeWalkM: todayBefore
        )
        if let session = activeSession, !session.isPractice {
            liveActivity.start(padName: session.padName ?? connectedPadName ?? "Walking pad", unit: unit, state: activityState())
        }
    }

    private func finishWalk(_ final: SessionSummary, samples: [SessionSample], in context: ModelContext) {
        defer {
            activeSession = nil
            resumeBase = nil
            summary = nil
            milestones = nil
            pausedAt = nil
        }
        guard let session = activeSession else { return }
        WalkStore.append(samples, to: session, offsetM: resumeBase?.distanceM ?? 0, in: context)
        WalkStore.apply(final, to: session, base: resumeBase)
        if let start = pausedAt, let end = session.endedAt, end > start {
            session.pauseIntervals.append(DateInterval(start: start, end: end))
        }
        session.status = .completed
        try? context.save()
        liveActivity.end(activityState(from: final))
        savedCount += 1
        lastSavedDistanceM = session.distanceM
        announce("Walk saved, \(Fmt.spokenDistance(session.distanceM, settings.unit))")
        if final.isAccidentalNudge, resumeBase == nil {
            pendingNudge = session
        } else {
            syncFinished(session)
        }
        WidgetPublisher.publish(context, walking: false, force: true)
    }

    /// Health and Strava, for a kept walk from the pad.
    func syncFinished(_ session: WalkSession) {
        guard !session.isPractice, session.status == .completed else { return }
        let threshold = settings.runningSpeedCenti
        if settings.healthEnabled {
            Task {
                await health.write(session, runningThresholdCenti: threshold)
                try? context?.save()
            }
        }
        if settings.stravaAutoUpload, strava.isConnected {
            let clientID = settings.stravaClientID
            Task {
                do {
                    try await strava.upload(session, clientID: clientID, runningThresholdCenti: threshold)
                } catch {
                    stravaError = error.localizedDescription
                }
                try? context?.save()
            }
        }
    }

    func uploadToStrava(_ session: WalkSession) async {
        do {
            try await strava.upload(session, clientID: settings.stravaClientID, runningThresholdCenti: settings.runningSpeedCenti)
        } catch {
            stravaError = error.localizedDescription
        }
        try? context?.save()
    }

    /// Writes earlier walks to Health, only when the owner asks.
    func backfillHealth() async -> Int {
        guard let context else { return 0 }
        var count = 0
        for session in WalkStore.kept(WalkStore.sessions(in: context), includePractice: false) where session.status == .completed && session.healthWorkoutUUID == nil {
            await health.write(session, runningThresholdCenti: settings.runningSpeedCenti)
            if session.healthWorkoutUUID != nil { count += 1 }
        }
        try? context.save()
        return count
    }

    private func refresh() {
        summary = pipeline.engine.summary
        guard let summary, let session = activeSession, let context else { return }
        WalkStore.apply(summary, to: session, base: resumeBase)
        for milestone in milestones?.update(walkM: session.distanceM) ?? [] {
            switch milestone {
            case let .wholeUnit(count):
                let unit = settings.unit
                announce("\(count) \(count == 1 ? (unit == .kilometres ? "kilometre" : "mile") : unit.spokenName)")
            case .dailyGoalReached:
                announce("Daily goal reached")
            }
        }
        if !session.isPractice {
            liveActivity.update(activityState())
            WidgetPublisher.publish(context, walking: true)
        }
        if nowMs - lastSaveMs > 10_000 {
            lastSaveMs = nowMs
            try? context.save()
        }
    }

    private func activityState(from source: SessionSummary? = nil) -> WalkActivityAttributes.ContentState {
        let summary = source ?? self.summary
        return WalkActivityAttributes.ContentState(
            distanceM: (resumeBase?.distanceM ?? 0) + (summary?.distanceM ?? 0),
            speedCenti: summary?.currentSpeedCenti ?? 0,
            movingTimeMs: (resumeBase?.movingTimeMs ?? 0) + (summary?.movingTimeMs ?? 0),
            inclineDeci: inclineFieldObserved ? summary?.currentInclineDeci : nil,
            paused: summary?.phase == .paused
        )
    }

    private func resetPipeline() {
        let configuration = context.map { WalkStore.settings(in: $0).sessionConfiguration } ?? SessionConfiguration()
        pipeline = FTMSPipeline(configuration: configuration)
        inclineFieldObserved = false
        summary = nil
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.apply(self.pipeline.tick(nowMs: self.nowMs))
                let (events, next) = self.belt.tick(nowMs: MonotonicClock.nowMs())
                if !events.isEmpty { self.handleBelt(events, next: next) }
                if let since = self.reconnectingSince, self.linkState == .reconnecting, Date.now.timeIntervalSince(since) > 15 {
                    self.linkState = .outOfRange
                }
            }
        }
    }

    private func recoverUnfinished() {
        guard let context else { return }
        for session in WalkStore.unfinished(in: context) {
            if session.isPractice || Date.now.timeIntervalSince(WalkStore.lastActivity(of: session)) > 15 * 60 || resumable != nil {
                WalkStore.close(session, in: context)
            } else {
                resumable = session
            }
        }
    }

    /// Discarded walks older than 30 days leave the store.
    private func purgeDiscarded() {
        guard let context else { return }
        let cutoff = Date.now.addingTimeInterval(-30 * 86_400)
        for session in WalkStore.sessions(in: context) where session.status == .discarded && (session.discardedAt ?? .distantPast) < cutoff {
            context.delete(session)
        }
        try? context.save()
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: - Copy

    static func describe(_ reason: BeltController.Refusal) -> String {
        switch reason {
        case .notEnabled: "Belt control is off in Settings."
        case .notConnected: "The pad is not connected."
        case .indicationsNotEnabled: "The pad has not confirmed the control channel yet."
        case .noRange: "The pad's supported range has not been read, so commands are refused."
        case .outOfRange: "That target is outside the range the pad supports."
        case .notSupported: "The pad does not accept that target."
        case .procedureAlreadyInProgress: "The pad is still answering the previous command."
        }
    }

    static func describe(_ event: BeltController.Event) -> String {
        switch event {
        case .permissionGranted: "control granted"
        case let .permissionRefused(code): "control refused (\(describe(code)))"
        case let .succeeded(command): "\(describe(command)) succeeded"
        case let .failed(command, code): "\(describe(command)) failed (\(describe(code)))"
        case let .timedOut(command): "\(command.map(describe) ?? "Request Control") timed out"
        case .permissionLost: "control permission lost"
        }
    }

    static func describe(_ command: BeltCommand) -> String {
        switch command {
        case .start: "Start"
        case .pause: "Pause"
        case .stop: "Stop"
        case let .setSpeed(centi): "speed \(Fmt.speed(centi, .kilometres))"
        case let .setIncline(deci): "incline \(Fmt.incline(deci))"
        }
    }

    static func describe(_ code: ControlPointResultCode?) -> String {
        switch code {
        case .success: "success"
        case .opcodeNotSupported: "not supported"
        case .invalidParameter: "invalid value"
        case .operationFailed: "operation failed"
        case .controlNotPermitted: "control not permitted"
        case nil: "unknown result"
        }
    }
}

extension WalkModel {
    /// A model for previews: a replay transport that never starts.
    static var preview: WalkModel {
        WalkModel(transport: ReplayPadTransport(scenario: .y5Capture))
    }

    /// A model showing a walk in progress, for previews only.
    ///
    /// - Parameter inclineDeci: `nil` leaves the inclination flag clear (incline
    ///   unavailable); a value, including 0, is a reported incline.
    static func previewWalking(inclineDeci: Int?) -> WalkModel {
        let model = WalkModel(transport: ReplayPadTransport(scenario: .y5Capture))
        let events = Simulator.walk(seconds: 95, speedCenti: 320, quantumM: 10, startDistanceM: 1790, startEnergyKcal: 143) { _ in inclineDeci }
        var pipeline = FTMSPipeline()
        for case let .treadmillData(atMs, bytes) in events {
            _ = pipeline.treadmillData(bytes, atMs: atMs)
        }
        model.summary = pipeline.engine.summary
        model.inclineFieldObserved = pipeline.inclineFieldObserved
        model.connectedPadName = "HomeFitnessCode Y5"
        model.linkState = .connected
        return model
    }
}
