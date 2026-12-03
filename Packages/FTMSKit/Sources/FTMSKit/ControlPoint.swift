/// Fitness Machine Control Point (`0x2AD9`) requests. Encode and decode only.
///
/// The logging connection never writes this characteristic. `PadCentral`
/// performs the write in the Control phase, after indications are enabled.
public enum ControlPointRequest: Sendable, Equatable {
    case requestControl
    /// Zeros the pad's elapsed time. The UI does not send it.
    case reset
    /// 0.01 km/h.
    case setTargetSpeed(centi: Int)
    /// 0.1 percent.
    case setTargetInclination(deci: Int)
    case startOrResume
    case stop
    case pause

    public var opcode: UInt8 {
        switch self {
        case .requestControl: 0x00
        case .reset: 0x01
        case .setTargetSpeed: 0x02
        case .setTargetInclination: 0x03
        case .startOrResume: 0x07
        case .stop, .pause: 0x08
        }
    }

    public func encoded() -> [UInt8] {
        var writer = ByteWriter()
        writer.u8(opcode)
        switch self {
        case .requestControl, .reset, .startOrResume:
            break
        case let .setTargetSpeed(centi):
            writer.u16(UInt16(clamping: centi))
        case let .setTargetInclination(deci):
            writer.s16(Int16(clamping: deci))
        case .stop:
            writer.u8(0x01)
        case .pause:
            writer.u8(0x02)
        }
        return writer.bytes
    }

    public static func decode(_ bytes: [UInt8]) throws(FTMSParseError) -> ControlPointRequest? {
        guard let opcode = bytes.first else { throw .tooShort(needed: 1, available: 0) }
        var reader = ByteReader(bytes, offset: 1)
        switch opcode {
        case 0x00: return .requestControl
        case 0x01: return .reset
        case 0x02: return .setTargetSpeed(centi: Int(try reader.u16("target speed")))
        case 0x03: return .setTargetInclination(deci: Int(try reader.s16("target inclination")))
        case 0x07: return .startOrResume
        case 0x08:
            switch try reader.u8("stop parameter") {
            case 0x01: return .stop
            case 0x02: return .pause
            default: return nil
            }
        default: return nil
        }
    }
}

public enum ControlPointResultCode: UInt8, Sendable, Equatable {
    case success = 0x01
    case opcodeNotSupported = 0x02
    case invalidParameter = 0x03
    case operationFailed = 0x04
    case controlNotPermitted = 0x05
}

/// The indication: `0x80`, the request opcode, then a result code.
public struct ControlPointResponse: Sendable, Equatable {
    public static let responseOpcode: UInt8 = 0x80

    public var requestOpcode: UInt8
    public var rawResult: UInt8
    public var parameter: [UInt8]

    public var result: ControlPointResultCode? { ControlPointResultCode(rawValue: rawResult) }
    public var succeeded: Bool { result == .success }

    public init(requestOpcode: UInt8, rawResult: UInt8, parameter: [UInt8] = []) {
        self.requestOpcode = requestOpcode
        self.rawResult = rawResult
        self.parameter = parameter
    }

    public static func decode(_ bytes: [UInt8]) throws(FTMSParseError) -> ControlPointResponse? {
        guard bytes.count >= 3 else { throw .tooShort(needed: 3, available: bytes.count) }
        guard bytes[0] == responseOpcode else { return nil }
        return ControlPointResponse(requestOpcode: bytes[1], rawResult: bytes[2], parameter: Array(bytes.dropFirst(3)))
    }

    public func encoded() -> [UInt8] {
        [Self.responseOpcode, requestOpcode, rawResult] + parameter
    }
}

public enum ControlTargetError: Error, Sendable, Equatable {
    /// No range was read and no fallback was passed explicitly.
    case noRange
    case outOfRange
}

/// Clamps targets to the supported range. A target outside the range is refused.
public enum ControlTargets {
    public static func speed(_ centi: Int, range: SpeedRange?) throws(ControlTargetError) -> Int {
        guard let range else { throw .noRange }
        guard let value = range.validated(centi) else { throw .outOfRange }
        return value
    }

    public static func inclination(_ deci: Int, range: InclinationRange?) throws(ControlTargetError) -> Int {
        guard let range else { throw .noRange }
        guard let value = range.validated(deci) else { throw .outOfRange }
        return value
    }
}

/// One procedure at a time on the control point.
///
/// A write while a procedure is open is refused with `procedureAlreadyInProgress`
/// (the spec's ATT error `0xFE`). Stop is never stacked on an open procedure:
/// it is queued as the next write, and it replaces any queued target change.
public struct ControlPointGate: Sendable {
    public enum Refusal: Error, Sendable, Equatable {
        case procedureAlreadyInProgress
        case indicationsNotEnabled
    }

    public enum Outcome: Sendable, Equatable {
        case succeeded(ControlPointRequest)
        case failed(ControlPointRequest, ControlPointResultCode?)
        case timedOut(ControlPointRequest)
    }

    /// The ATT error a peripheral returns for a write during an open procedure.
    public static let procedureAlreadyInProgressATTError: UInt8 = 0xFE
    public static let timeoutMs = 3000

    public var indicationsEnabled = false
    public private(set) var open: (request: ControlPointRequest, sentAtMs: Int)?
    public private(set) var queuedStop = false

    public init() {}

    /// Returns the bytes to write, or a refusal.
    public mutating func begin(_ request: ControlPointRequest, atMs: Int) throws(Refusal) -> [UInt8] {
        guard indicationsEnabled else { throw .indicationsNotEnabled }
        if open != nil {
            if request == .stop {
                queuedStop = true
            }
            throw .procedureAlreadyInProgress
        }
        open = (request, atMs)
        return request.encoded()
    }

    /// Closes the open procedure with its indication. Returns the outcome and,
    /// when Stop was queued, the Stop bytes to write next.
    public mutating func receive(_ response: ControlPointResponse, atMs: Int) -> (outcome: Outcome?, next: [UInt8]?) {
        guard let current = open, response.requestOpcode == current.request.opcode else { return (nil, nil) }
        open = nil
        let outcome: Outcome = response.succeeded
            ? .succeeded(current.request)
            : .failed(current.request, response.result)
        return (outcome, takeQueuedStop(atMs: atMs))
    }

    /// Fails the open procedure after three seconds without an indication.
    public mutating func checkTimeout(nowMs: Int) -> (outcome: Outcome?, next: [UInt8]?) {
        guard let current = open, nowMs - current.sentAtMs >= Self.timeoutMs else { return (nil, nil) }
        open = nil
        return (.timedOut(current.request), takeQueuedStop(atMs: nowMs))
    }

    /// Clears everything, for a disconnect or `0xFF` Control Permission Lost.
    public mutating func dropPermission() {
        open = nil
        queuedStop = false
    }

    private mutating func takeQueuedStop(atMs: Int) -> [UInt8]? {
        guard queuedStop else { return nil }
        queuedStop = false
        open = (.stop, atMs)
        return ControlPointRequest.stop.encoded()
    }
}
