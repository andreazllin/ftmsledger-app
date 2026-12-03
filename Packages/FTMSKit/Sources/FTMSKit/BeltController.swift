/// What the owner asked the belt to do.
public enum BeltCommand: Sendable, Equatable {
    case start
    case pause
    case stop
    /// 0.01 km/h.
    case setSpeed(centi: Int)
    /// 0.1 percent.
    case setIncline(deci: Int)

    var request: ControlPointRequest {
        switch self {
        case .start: .startOrResume
        case .pause: .pause
        case .stop: .stop
        case let .setSpeed(centi): .setTargetSpeed(centi: centi)
        case let .setIncline(deci): .setTargetInclination(deci: deci)
        }
    }

    init?(_ request: ControlPointRequest) {
        switch request {
        case .startOrResume: self = .start
        case .pause: self = .pause
        case .stop: self = .stop
        case let .setTargetSpeed(centi): self = .setSpeed(centi: centi)
        case let .setTargetInclination(deci): self = .setIncline(deci: deci)
        case .requestControl, .reset: return nil
        }
    }

    var isTarget: Bool {
        switch self {
        case .setSpeed, .setIncline: true
        default: false
        }
    }
}

/// The control-phase rules around the Fitness Machine Control Point.
///
/// - Off unless the owner enabled it.
/// - Indications on `0x2AD9` before any write.
/// - Request Control before the first command, and again after permission is lost.
/// - One procedure at a time; the indication, not the write response, is success.
/// - Targets are clamped to the read range, or refused.
/// - The first Start of a connection needs a confirmation.
/// - Stop is always the next procedure and drops any queued target change.
/// - A disconnect clears permission, and nothing is sent when the link returns.
///
/// It produces bytes and never writes them; `PadCentral` does that. Reset
/// (`0x01`) is not reachable from here.
public struct BeltController: Sendable {
    public enum Response: Sendable, Equatable {
        /// Write these bytes to `0x2AD9`, with response.
        case write([UInt8])
        /// Ask the owner, then send again with `confirmed: true`.
        case needsConfirmation(BeltCommand)
        /// Sent after the open procedure finishes.
        case queued
        case refused(Refusal)
    }

    public enum Refusal: Error, Sendable, Equatable {
        case notEnabled
        case notConnected
        case indicationsNotEnabled
        case noRange
        case outOfRange
        case notSupported
        case procedureAlreadyInProgress
    }

    public enum Event: Sendable, Equatable {
        case permissionGranted
        case permissionRefused(ControlPointResultCode?)
        case succeeded(BeltCommand)
        case failed(BeltCommand, ControlPointResultCode?)
        case timedOut(BeltCommand?)
        case permissionLost
    }

    public var enabled = false
    public var speedRange: SpeedRange?
    public var inclinationRange: InclinationRange?
    public var features: FitnessMachineFeatures?
    public private(set) var connected = false
    public private(set) var hasPermission = false
    public private(set) var startConfirmedThisConnection = false
    /// Set by a disconnect while the belt was moving. The UI names the remote.
    public private(set) var beltMayBeMoving = false
    private var gate = ControlPointGate()
    private var pending: BeltCommand?

    public init() {}

    public var indicationsEnabled: Bool { gate.indicationsEnabled }
    public var procedureOpen: Bool { gate.open != nil }

    public mutating func didConnect() {
        connected = true
        hasPermission = false
        startConfirmedThisConnection = false
        beltMayBeMoving = false
        pending = nil
        gate = ControlPointGate()
    }

    public mutating func indicationsChanged(enabled: Bool) {
        gate.indicationsEnabled = enabled
    }

    public mutating func didDisconnect(beltWasMoving: Bool) {
        connected = false
        hasPermission = false
        startConfirmedThisConnection = false
        pending = nil
        gate.dropPermission()
        gate.indicationsEnabled = false
        beltMayBeMoving = beltWasMoving
    }

    public mutating func acknowledgeBeltWarning() {
        beltMayBeMoving = false
    }

    public mutating func send(_ command: BeltCommand, confirmed: Bool = false, atMs: Int) -> Response {
        guard enabled else { return .refused(.notEnabled) }
        guard connected else { return .refused(.notConnected) }
        guard gate.indicationsEnabled else { return .refused(.indicationsNotEnabled) }

        var command = command
        switch command {
        case let .setSpeed(centi):
            if let features, !features.speedTarget { return .refused(.notSupported) }
            do { command = .setSpeed(centi: try ControlTargets.speed(centi, range: speedRange)) } catch {
                return .refused(error == .noRange ? .noRange : .outOfRange)
            }
        case let .setIncline(deci):
            if let features, !features.inclinationTarget { return .refused(.notSupported) }
            do { command = .setIncline(deci: try ControlTargets.inclination(deci, range: inclinationRange)) } catch {
                return .refused(error == .noRange ? .noRange : .outOfRange)
            }
        case .start:
            if !startConfirmedThisConnection {
                guard confirmed else { return .needsConfirmation(.start) }
                startConfirmedThisConnection = true
            }
        case .pause, .stop:
            break
        }

        if gate.open != nil {
            guard command == .stop else { return .refused(.procedureAlreadyInProgress) }
            pending = nil
            _ = try? gate.begin(.stop, atMs: atMs) // queues Stop as the next procedure
            return .queued
        }

        do {
            if !hasPermission {
                pending = command
                return .write(try gate.begin(.requestControl, atMs: atMs))
            }
            return .write(try gate.begin(command.request, atMs: atMs))
        } catch {
            return .refused(error == .indicationsNotEnabled ? .indicationsNotEnabled : .procedureAlreadyInProgress)
        }
    }

    /// Request Control on its own: the first step of the bring-up checklist.
    public mutating func requestControl(atMs: Int) -> Response {
        guard enabled else { return .refused(.notEnabled) }
        guard connected else { return .refused(.notConnected) }
        guard gate.indicationsEnabled else { return .refused(.indicationsNotEnabled) }
        guard gate.open == nil else { return .refused(.procedureAlreadyInProgress) }
        pending = nil
        do {
            return .write(try gate.begin(.requestControl, atMs: atMs))
        } catch {
            return .refused(.procedureAlreadyInProgress)
        }
    }

    /// An indication from `0x2AD9`. Returns what happened and the next write, if any.
    public mutating func receive(indication bytes: [UInt8], atMs: Int) -> (events: [Event], next: [UInt8]?) {
        guard let response = (try? ControlPointResponse.decode(bytes)) ?? nil else { return ([], nil) }
        let wasRequestControl = gate.open?.request == .requestControl
        let (outcome, queuedStop) = gate.receive(response, atMs: atMs)
        guard let outcome else { return ([], nil) }
        var events: [Event] = []
        if wasRequestControl {
            if case .succeeded = outcome {
                hasPermission = true
                events.append(.permissionGranted)
            } else if case let .failed(_, code) = outcome {
                events.append(.permissionRefused(code))
                pending = nil
            }
        } else {
            events.append(map(outcome))
        }
        if let queuedStop {
            pending = nil
            return (events, queuedStop)
        }
        if hasPermission, let command = pending {
            pending = nil
            if let bytes = try? gate.begin(command.request, atMs: atMs) {
                return (events, bytes)
            }
        }
        return (events, nil)
    }

    /// The three-second wait for an indication.
    public mutating func tick(nowMs: Int) -> (events: [Event], next: [UInt8]?) {
        let open = gate.open?.request
        let (outcome, queuedStop) = gate.checkTimeout(nowMs: nowMs)
        guard outcome != nil else { return ([], nil) }
        if open == .requestControl { pending = nil }
        return ([.timedOut(open.flatMap(BeltCommand.init))], queuedStop)
    }

    public mutating func machineStatus(_ status: MachineStatus) -> [Event] {
        guard status == .controlPermissionLost, hasPermission else { return [] }
        hasPermission = false
        return [.permissionLost]
    }

    private func map(_ outcome: ControlPointGate.Outcome) -> Event {
        switch outcome {
        case let .succeeded(request): .succeeded(BeltCommand(request) ?? .stop)
        case let .failed(request, code): .failed(BeltCommand(request) ?? .stop, code)
        case let .timedOut(request): .timedOut(BeltCommand(request))
        }
    }
}
