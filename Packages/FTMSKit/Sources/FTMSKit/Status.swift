/// Training Status (`0x2AD3`) values.
public enum TrainingStatusValue: Sendable, Equatable {
    case other
    case idle
    case warmingUp
    case lowIntensityInterval
    case highIntensityInterval
    case recoveryInterval
    case coolDown
    case manualMode
    case preWorkout
    case postWorkout
    /// Any other defined or reserved value. Stored and otherwise ignored.
    case unknown(UInt8)

    public init(rawValue: UInt8) {
        switch rawValue {
        case 0x00: self = .other
        case 0x01: self = .idle
        case 0x02: self = .warmingUp
        case 0x03: self = .lowIntensityInterval
        case 0x04: self = .highIntensityInterval
        case 0x05: self = .recoveryInterval
        case 0x0B: self = .coolDown
        case 0x0D: self = .manualMode
        case 0x0E: self = .preWorkout
        case 0x0F: self = .postWorkout
        default: self = .unknown(rawValue)
        }
    }

    /// `false` for idle, pre-workout, and post-workout; `true` for manual and
    /// interval modes; `nil` when the value says nothing about the belt.
    ///
    /// Training Status never opens a session by itself: a pad can sit in
    /// manual mode with the belt stopped.
    public var suggestsWalking: Bool? {
        switch self {
        case .idle, .preWorkout, .postWorkout: false
        case .manualMode, .lowIntensityInterval, .highIntensityInterval, .recoveryInterval, .warmingUp, .coolDown: true
        default: nil
        }
    }
}

public struct TrainingStatus: Sendable, Equatable {
    public var flags: UInt8
    public var raw: UInt8
    public var value: TrainingStatusValue
    public var text: String?

    public static func parse(_ bytes: [UInt8]) throws(FTMSParseError) -> TrainingStatus {
        guard bytes.count >= 2 else { throw .tooShort(needed: 2, available: bytes.count) }
        var reader = ByteReader(bytes)
        let flags = try reader.u8("flags")
        let raw = try reader.u8("training status")
        var text: String?
        if flags & 0x01 != 0, !reader.isAtEnd {
            text = String(decoding: reader.rest(), as: UTF8.self)
        }
        return TrainingStatus(flags: flags, raw: raw, value: TrainingStatusValue(rawValue: raw), text: text)
    }
}

/// Fitness Machine Status (`0x2ADA`) notifications.
public enum MachineStatus: Sendable, Equatable {
    public enum StopKind: Sendable, Equatable {
        case stop
        case pause
        case unknown(UInt8)
    }

    case reset
    case stoppedOrPausedByUser(StopKind)
    case stoppedBySafetyKey
    case startedOrResumedByUser
    /// 0.01 km/h. A target, not a measured speed.
    case targetSpeedChanged(centi: Int)
    /// 0.1 percent. A target, not a measured incline.
    case targetInclineChanged(deci: Int)
    case controlPermissionLost
    case other(opcode: UInt8, parameter: [UInt8])

    public static func parse(_ bytes: [UInt8]) throws(FTMSParseError) -> MachineStatus {
        guard let opcode = bytes.first else { throw .tooShort(needed: 1, available: 0) }
        var reader = ByteReader(bytes, offset: 1)
        switch opcode {
        case 0x01:
            return .reset
        case 0x02:
            switch try reader.u8("stop parameter") {
            case 0x01: return .stoppedOrPausedByUser(.stop)
            case 0x02: return .stoppedOrPausedByUser(.pause)
            case let other: return .stoppedOrPausedByUser(.unknown(other))
            }
        case 0x03:
            return .stoppedBySafetyKey
        case 0x04:
            return .startedOrResumedByUser
        case 0x05:
            return .targetSpeedChanged(centi: Int(try reader.u16("target speed")))
        case 0x06:
            return .targetInclineChanged(deci: Int(try reader.s16("target inclination")))
        case 0xFF:
            return .controlPermissionLost
        default:
            return .other(opcode: opcode, parameter: reader.rest())
        }
    }
}
