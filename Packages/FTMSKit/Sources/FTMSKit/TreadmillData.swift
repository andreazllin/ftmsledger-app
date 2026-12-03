/// Flag word at the start of Treadmill Data (`0x2ACD`).
///
/// Bit 0 is inverted relative to every other bit: when it is 0, Instantaneous
/// Speed is present.
public struct TreadmillDataFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let moreData = Self(rawValue: 1 << 0)
    public static let averageSpeed = Self(rawValue: 1 << 1)
    public static let totalDistance = Self(rawValue: 1 << 2)
    public static let inclination = Self(rawValue: 1 << 3)
    public static let elevationGain = Self(rawValue: 1 << 4)
    public static let instantaneousPace = Self(rawValue: 1 << 5)
    public static let averagePace = Self(rawValue: 1 << 6)
    public static let expendedEnergy = Self(rawValue: 1 << 7)
    public static let heartRate = Self(rawValue: 1 << 8)
    public static let metabolicEquivalent = Self(rawValue: 1 << 9)
    public static let elapsedTime = Self(rawValue: 1 << 10)
    public static let remainingTime = Self(rawValue: 1 << 11)
    public static let forceAndPower = Self(rawValue: 1 << 12)

    /// Instantaneous Speed is present when More Data is clear.
    public var hasInstantaneousSpeed: Bool { !contains(.moreData) }
}

/// Width of the two pace fields. See the plan's "Pace width" section.
public enum PaceWidth: Int, Sendable, Hashable, CaseIterable {
    /// 0.1 km/min, the layout budget firmware tends to copy.
    case oneByte = 1
    /// Seconds per 500 m, the current SIG YAML.
    case twoBytes = 2
}

/// One decoded Treadmill Data notification.
///
/// `nil` means the flag omitted the field or the pad sent the "not available"
/// sentinel. A present zero stays zero.
public struct TreadmillData: Sendable, Equatable {
    public var flags: TreadmillDataFlags
    /// 0.01 km/h.
    public var instantaneousSpeedCenti: Int?
    /// 0.01 km/h.
    public var averageSpeedCenti: Int?
    /// Metres since the pad's training session started.
    public var totalDistanceM: Int?
    /// 0.1 percent, positive is uphill. `nil` for `0x7FFF` or when the flag is clear.
    public var inclinationDeci: Int?
    /// 0.1 degree. `nil` for `0x7FFF` or when the flag is clear.
    public var rampAngleDeci: Int?
    /// 0.1 metre.
    public var positiveElevationGainDeciM: Int?
    /// 0.1 metre.
    public var negativeElevationGainDeciM: Int?
    public var instantaneousPaceRaw: Int?
    public var averagePaceRaw: Int?
    /// The width used for the pace fields, when either was present.
    public var paceWidth: PaceWidth?
    public var totalEnergyKcal: Int?
    public var energyPerHourKcal: Int?
    public var energyPerMinuteKcal: Int?
    public var heartRateBPM: Int?
    /// 0.1 MET.
    public var metabolicEquivalentDeci: Int?
    /// Seconds since the pad's training session started.
    public var elapsedTimeS: Int?
    public var remainingTimeS: Int?
    public var forceOnBeltN: Int?
    public var powerOutputW: Int?

    public init(flags: TreadmillDataFlags = []) {
        self.flags = flags
    }

    /// The inclination flag was set, even if the value was the sentinel.
    public var inclinationFieldPresent: Bool { flags.contains(.inclination) }

    /// Copies every field present in `other` over this record.
    mutating func merge(continuation other: TreadmillData) {
        flags.formUnion(other.flags.subtracting(.moreData))
        averageSpeedCenti = other.averageSpeedCenti ?? averageSpeedCenti
        totalDistanceM = other.totalDistanceM ?? totalDistanceM
        if other.inclinationFieldPresent {
            inclinationDeci = other.inclinationDeci
            rampAngleDeci = other.rampAngleDeci
        }
        positiveElevationGainDeciM = other.positiveElevationGainDeciM ?? positiveElevationGainDeciM
        negativeElevationGainDeciM = other.negativeElevationGainDeciM ?? negativeElevationGainDeciM
        instantaneousPaceRaw = other.instantaneousPaceRaw ?? instantaneousPaceRaw
        averagePaceRaw = other.averagePaceRaw ?? averagePaceRaw
        paceWidth = other.paceWidth ?? paceWidth
        totalEnergyKcal = other.totalEnergyKcal ?? totalEnergyKcal
        energyPerHourKcal = other.energyPerHourKcal ?? energyPerHourKcal
        energyPerMinuteKcal = other.energyPerMinuteKcal ?? energyPerMinuteKcal
        heartRateBPM = other.heartRateBPM ?? heartRateBPM
        metabolicEquivalentDeci = other.metabolicEquivalentDeci ?? metabolicEquivalentDeci
        elapsedTimeS = other.elapsedTimeS ?? elapsedTimeS
        remainingTimeS = other.remainingTimeS ?? remainingTimeS
        forceOnBeltN = other.forceOnBeltN ?? forceOnBeltN
        powerOutputW = other.powerOutputW ?? powerOutputW
    }
}

/// Decodes Treadmill Data (`0x2ACD`) with a cursor.
public enum TreadmillDataParser {
    static let signedUnavailable: Int16 = 0x7FFF

    /// Parses one notification.
    ///
    /// - Parameter lockedPaceWidth: the width already locked for this connection.
    ///   Only consulted when both widths would consume the buffer exactly.
    public static func parse(_ bytes: [UInt8], lockedPaceWidth: PaceWidth? = nil) throws(FTMSParseError) -> TreadmillData {
        guard bytes.count >= 2 else { throw .tooShort(needed: 2, available: bytes.count) }
        var reader = ByteReader(bytes)
        let flags = TreadmillDataFlags(rawValue: try reader.u16("flags"))
        var data = TreadmillData(flags: flags)

        // Fields before pace. These do not depend on the pace guess.
        if flags.hasInstantaneousSpeed {
            data.instantaneousSpeedCenti = Int(try reader.u16("instantaneous speed"))
        }
        if flags.contains(.averageSpeed) {
            data.averageSpeedCenti = Int(try reader.u16("average speed"))
        }
        if flags.contains(.totalDistance) {
            let raw = try reader.u24("total distance")
            data.totalDistanceM = raw == 0xFF_FFFF ? nil : Int(raw)
        }
        if flags.contains(.inclination) {
            let incline = try reader.s16("inclination")
            let ramp = try reader.s16("ramp angle")
            data.inclinationDeci = incline == signedUnavailable ? nil : Int(incline)
            data.rampAngleDeci = ramp == signedUnavailable ? nil : Int(ramp)
        }
        if flags.contains(.elevationGain) {
            data.positiveElevationGainDeciM = Int(try reader.u16("positive elevation gain"))
            data.negativeElevationGainDeciM = Int(try reader.u16("negative elevation gain"))
        }

        let paceFields = (flags.contains(.instantaneousPace) ? 1 : 0) + (flags.contains(.averagePace) ? 1 : 0)
        if paceFields > 0 {
            let tail = tailLength(flags)
            let fits = [PaceWidth.twoBytes, .oneByte].filter { paceFields * $0.rawValue + tail == reader.remaining }
            let width: PaceWidth
            switch fits.count {
            case 1: width = fits[0]
            case 0: throw .paceWidthMismatch(remaining: reader.remaining)
            default: width = lockedPaceWidth ?? .oneByte
            }
            data.paceWidth = width
            if flags.contains(.instantaneousPace) {
                data.instantaneousPaceRaw = try readPace(&reader, width, "instantaneous pace")
            }
            if flags.contains(.averagePace) {
                data.averagePaceRaw = try readPace(&reader, width, "average pace")
            }
        }

        if flags.contains(.expendedEnergy) {
            let total = try reader.u16("total energy")
            let perHour = try reader.u16("energy per hour")
            let perMinute = try reader.u8("energy per minute")
            data.totalEnergyKcal = total == 0xFFFF ? nil : Int(total)
            data.energyPerHourKcal = perHour == 0xFFFF ? nil : Int(perHour)
            data.energyPerMinuteKcal = perMinute == 0xFF ? nil : Int(perMinute)
        }
        if flags.contains(.heartRate) {
            data.heartRateBPM = Int(try reader.u8("heart rate"))
        }
        if flags.contains(.metabolicEquivalent) {
            data.metabolicEquivalentDeci = Int(try reader.u8("metabolic equivalent"))
        }
        if flags.contains(.elapsedTime) {
            data.elapsedTimeS = Int(try reader.u16("elapsed time"))
        }
        if flags.contains(.remainingTime) {
            data.remainingTimeS = Int(try reader.u16("remaining time"))
        }
        if flags.contains(.forceAndPower) {
            let force = try reader.s16("force on belt")
            let power = try reader.s16("power output")
            data.forceOnBeltN = force == signedUnavailable ? nil : Int(force)
            data.powerOutputW = power == signedUnavailable ? nil : Int(power)
        }

        if !reader.isAtEnd {
            throw .trailingBytes(reader.remaining)
        }
        return data
    }

    /// Bytes the flagged fields after pace consume.
    static func tailLength(_ flags: TreadmillDataFlags) -> Int {
        var length = 0
        if flags.contains(.expendedEnergy) { length += 5 }
        if flags.contains(.heartRate) { length += 1 }
        if flags.contains(.metabolicEquivalent) { length += 1 }
        if flags.contains(.elapsedTime) { length += 2 }
        if flags.contains(.remainingTime) { length += 2 }
        if flags.contains(.forceAndPower) { length += 4 }
        return length
    }

    private static func readPace(_ reader: inout ByteReader, _ width: PaceWidth, _ field: String) throws(FTMSParseError) -> Int {
        switch width {
        case .oneByte: Int(try reader.u8(field))
        case .twoBytes: Int(try reader.u16(field))
        }
    }
}

/// A complete record and the phone's monotonic time of its first notification.
public struct TimedRecord: Sendable, Equatable {
    public var record: TreadmillData
    public var atMs: Int

    public init(record: TreadmillData, atMs: Int) {
        self.record = record
        self.atMs = atMs
    }
}

/// Reassembles records split across notifications (FTMS section 4.19).
///
/// A notification with More Data clear starts a record and carries speed. A
/// continuation (More Data set) appends fields to the open record.
///
/// Most pads, the Y5 included, never split. Until a continuation is seen the
/// assembler hands each record over immediately, so the live screen is not a
/// notification behind. The first continuation switches the assembler into
/// holding mode for the rest of the connection; that first continuation is
/// dropped, because its record has already been handed on.
public struct TreadmillRecordAssembler: Sendable {
    public private(set) var holdsRecords: Bool
    public let maxPartialAgeMs: Int
    private var open: TimedRecord?
    private var lastEmitted: (elapsed: Int?, atMs: Int)?

    public init(holdsRecords: Bool = false, maxPartialAgeMs: Int = 2000) {
        self.holdsRecords = holdsRecords
        self.maxPartialAgeMs = maxPartialAgeMs
    }

    /// Accepts one parsed notification and returns the records that are complete.
    public mutating func accept(_ data: TreadmillData, atMs: Int) -> [TimedRecord] {
        var complete: [TimedRecord] = []
        if data.flags.hasInstantaneousSpeed {
            if holdsRecords {
                if let open { complete.append(open) }
                open = TimedRecord(record: data, atMs: atMs)
            } else {
                complete.append(TimedRecord(record: data, atMs: atMs))
                lastEmitted = (data.elapsedTimeS, atMs)
            }
            return complete
        }

        // Continuation.
        guard holdsRecords else {
            if lastEmitted != nil {
                holdsRecords = true
            }
            return complete
        }
        guard let current = open else { return complete }
        let tooOld = atMs - current.atMs > maxPartialAgeMs
        let elapsedDisagrees = current.record.elapsedTimeS != nil
            && data.elapsedTimeS != nil
            && current.record.elapsedTimeS != data.elapsedTimeS
        if tooOld || elapsedDisagrees {
            // The speed-bearing record stands on its own; the stray piece is dropped.
            complete.append(current)
            open = nil
            return complete
        }
        var merged = current.record
        merged.merge(continuation: data)
        open = TimedRecord(record: merged, atMs: current.atMs)
        return complete
    }

    /// Hands over the open record once it is older than the partial window.
    public mutating func flush(nowMs: Int) -> [TimedRecord] {
        guard let current = open, nowMs - current.atMs > maxPartialAgeMs else { return [] }
        open = nil
        return [current]
    }

    /// Hands over whatever is open, for a disconnect or the end of a replay.
    public mutating func finish() -> [TimedRecord] {
        defer { open = nil }
        return open.map { [$0] } ?? []
    }
}
