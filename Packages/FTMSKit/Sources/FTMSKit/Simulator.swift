/// Fields for one Treadmill Data notification. `nil` leaves the flag clear.
public struct TreadmillFields: Sendable, Equatable {
    /// When `true`, More Data is set and speed is omitted (a continuation).
    public var moreData = false
    public var speedCenti: Int?
    public var averageSpeedCenti: Int?
    public var distanceM: Int?
    /// Sets the inclination flag. The inner `nil` writes the `0x7FFF` sentinel.
    public var inclineDeci: Int??
    public var rampAngleDeci: Int = 0
    public var elevationDeciM: (positive: Int, negative: Int)?
    public var instantaneousPace: Int?
    public var averagePace: Int?
    public var paceWidth: PaceWidth = .oneByte
    public var totalEnergyKcal: Int?
    public var energyPerHourKcal = 0
    public var energyPerMinuteKcal = 0
    public var heartRateBPM: Int?
    public var metabolicEquivalentDeci: Int?
    public var elapsedS: Int?
    public var remainingS: Int?
    public var forceAndPower: (force: Int, power: Int)?

    public init() {}

    public static func == (lhs: TreadmillFields, rhs: TreadmillFields) -> Bool {
        TreadmillDataEncoder.encode(lhs) == TreadmillDataEncoder.encode(rhs)
    }
}

/// Builds the bytes the parser reads, flags included. The simulator never
/// hands the engine a pre-parsed sample.
public enum TreadmillDataEncoder {
    public static func encode(_ fields: TreadmillFields) -> [UInt8] {
        var flags: TreadmillDataFlags = []
        var body = ByteWriter()
        if fields.moreData {
            flags.insert(.moreData)
        } else {
            body.u16(UInt16(clamping: fields.speedCenti ?? 0))
        }
        if let average = fields.averageSpeedCenti {
            flags.insert(.averageSpeed)
            body.u16(UInt16(clamping: average))
        }
        if let distance = fields.distanceM {
            flags.insert(.totalDistance)
            body.u24(UInt32(clamping: distance))
        }
        if let incline = fields.inclineDeci {
            flags.insert(.inclination)
            body.s16(incline.map { Int16(clamping: $0) } ?? TreadmillDataParser.signedUnavailable)
            body.s16(Int16(clamping: fields.rampAngleDeci))
        }
        if let elevation = fields.elevationDeciM {
            flags.insert(.elevationGain)
            body.u16(UInt16(clamping: elevation.positive))
            body.u16(UInt16(clamping: elevation.negative))
        }
        for (flag, value) in [(TreadmillDataFlags.instantaneousPace, fields.instantaneousPace), (.averagePace, fields.averagePace)] {
            guard let value else { continue }
            flags.insert(flag)
            switch fields.paceWidth {
            case .oneByte: body.u8(UInt8(clamping: value))
            case .twoBytes: body.u16(UInt16(clamping: value))
            }
        }
        if let energy = fields.totalEnergyKcal {
            flags.insert(.expendedEnergy)
            body.u16(UInt16(clamping: energy))
            body.u16(UInt16(clamping: fields.energyPerHourKcal))
            body.u8(UInt8(clamping: fields.energyPerMinuteKcal))
        }
        if let heartRate = fields.heartRateBPM {
            flags.insert(.heartRate)
            body.u8(UInt8(clamping: heartRate))
        }
        if let met = fields.metabolicEquivalentDeci {
            flags.insert(.metabolicEquivalent)
            body.u8(UInt8(clamping: met))
        }
        if let elapsed = fields.elapsedS {
            flags.insert(.elapsedTime)
            body.u16(UInt16(truncatingIfNeeded: elapsed))
        }
        if let remaining = fields.remainingS {
            flags.insert(.remainingTime)
            body.u16(UInt16(clamping: remaining))
        }
        if let forcePower = fields.forceAndPower {
            flags.insert(.forceAndPower)
            body.s16(Int16(clamping: forcePower.force))
            body.s16(Int16(clamping: forcePower.power))
        }
        var header = ByteWriter()
        header.u16(flags.rawValue)
        return header.bytes + body.bytes
    }
}

/// One timed input to a transport: what a peripheral would have sent.
public enum SimulatorEvent: Sendable, Equatable {
    case treadmillData(atMs: Int, bytes: [UInt8])
    case machineStatus(atMs: Int, bytes: [UInt8])
    case disconnect(atMs: Int)
    case reconnect(atMs: Int)

    public var atMs: Int {
        switch self {
        case let .treadmillData(atMs, _), let .machineStatus(atMs, _), let .disconnect(atMs), let .reconnect(atMs): atMs
        }
    }
}

/// A pad that is not on the desk.
public enum SimulatorScenario: String, Sendable, CaseIterable, Identifiable {
    case y5Capture
    case steadyFlat
    case inclineRamp
    case inclineCommanded
    case distanceOmitted
    case frozenThenCatchUp
    case counterReset
    case reconnectGap
    case splitRecord
    case paceWidths
    case safetyKey

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .y5Capture: "Y5 capture, 3 December 2026"
        case .steadyFlat: "Steady 3 km/h, flat"
        case .inclineRamp: "Incline ramp 0–5 %"
        case .inclineCommanded: "Incline stuck at 0 %, targets 4 % and 8 %"
        case .distanceOmitted: "No distance field"
        case .frozenThenCatchUp: "Frozen counter, then a catch-up"
        case .counterReset: "Counter reset mid-walk"
        case .reconnectGap: "Reconnect with a new counter"
        case .splitRecord: "Split records"
        case .paceWidths: "Pace fields"
        case .safetyKey: "Safety key"
        }
    }

    /// Scenarios offered as a practice walk in Settings.
    public static let practice: [SimulatorScenario] = [.y5Capture, .steadyFlat, .inclineRamp, .inclineCommanded]

    public func events() -> [SimulatorEvent] {
        switch self {
        case .y5Capture:
            return Y5Capture.payloads.map { .treadmillData(atMs: $0.offsetMs, bytes: $0.bytes) }
        case .steadyFlat:
            return Simulator.walk(seconds: 180, quantumM: 10, incline: { _ in 0 })
        case .inclineRamp:
            return Simulator.walk(seconds: 120, quantumM: 1, incline: { second in min(50, second / 10 * 5) })
        case .inclineCommanded:
            var events = Simulator.walk(seconds: 120, quantumM: 1, incline: { _ in 0 })
            events.append(.machineStatus(atMs: 20_000, bytes: [0x06, 0x28, 0x00]))
            events.append(.machineStatus(atMs: 60_000, bytes: [0x06, 0x50, 0x00]))
            return events.sorted { $0.atMs < $1.atMs }
        case .distanceOmitted:
            return Simulator.walk(seconds: 60, quantumM: nil, incline: { _ in nil })
        case .frozenThenCatchUp:
            // 1 m counter from 400 m, frozen for 30 s at 3 km/h, then a 23 m jump.
            return (0...90).map { second in
                var fields = TreadmillFields()
                fields.speedCenti = 300
                let walked = second * 300 / 360
                switch second {
                case 0..<10: fields.distanceM = 400 + walked
                case 10..<40: fields.distanceM = 408
                default: fields.distanceM = 408 + 23 + (second - 40) * 300 / 360
                }
                fields.elapsedS = second
                return .treadmillData(atMs: second * 1000, bytes: TreadmillDataEncoder.encode(fields))
            }
        case .counterReset:
            // Walk 60 s, stop 10 s with the counter frozen, the counter resets, walk 60 s.
            return (0...130).map { second in
                var fields = TreadmillFields()
                switch second {
                case 0...60:
                    fields.speedCenti = 300
                    fields.distanceM = second * 300 / 360
                case 61...70:
                    fields.speedCenti = 0
                    fields.distanceM = 50
                default:
                    fields.speedCenti = 300
                    fields.distanceM = (second - 70) * 300 / 360
                }
                return .treadmillData(atMs: second * 1000, bytes: TreadmillDataEncoder.encode(fields))
            }
        case .reconnectGap:
            var events: [SimulatorEvent] = (0...30).map { second in
                var fields = TreadmillFields()
                fields.speedCenti = 300
                fields.distanceM = 1200 + second * 300 / 360
                return .treadmillData(atMs: second * 1000, bytes: TreadmillDataEncoder.encode(fields))
            }
            events.append(.disconnect(atMs: 30_500))
            events.append(.reconnect(atMs: 40_000))
            events += (41...71).map { second in
                var fields = TreadmillFields()
                fields.speedCenti = 300
                fields.distanceM = (second - 41) * 300 / 360
                return .treadmillData(atMs: second * 1000, bytes: TreadmillDataEncoder.encode(fields))
            }
            return events
        case .splitRecord:
            return (0...30).flatMap { second -> [SimulatorEvent] in
                var first = TreadmillFields()
                first.speedCenti = 300
                first.distanceM = second * 300 / 360
                first.elapsedS = second
                var second2 = TreadmillFields()
                second2.moreData = true
                second2.totalEnergyKcal = 10 + second / 10
                second2.elapsedS = second
                return [
                    .treadmillData(atMs: second * 1000, bytes: TreadmillDataEncoder.encode(first)),
                    .treadmillData(atMs: second * 1000 + 50, bytes: TreadmillDataEncoder.encode(second2)),
                ]
            }
        case .paceWidths:
            return (0...30).map { second in
                var fields = TreadmillFields()
                fields.speedCenti = 300
                fields.distanceM = second * 300 / 360
                fields.instantaneousPace = 5 // 0.5 km/min
                fields.paceWidth = .oneByte
                fields.elapsedS = 600 + second
                return .treadmillData(atMs: second * 1000, bytes: TreadmillDataEncoder.encode(fields))
            }
        case .safetyKey:
            var events = Simulator.walk(seconds: 20, quantumM: 1, incline: { _ in nil })
            events.append(.machineStatus(atMs: 20_500, bytes: [0x03]))
            return events
        }
    }
}

public enum Simulator {
    /// A walk at one notification per second.
    ///
    /// The pad's internal distance is exact; the published counter is floored to
    /// `quantumM`, or omitted when `quantumM` is `nil`. `incline` returns the
    /// measured value for a second, or `nil` to leave the flag clear.
    public static func walk(
        seconds: Int,
        speedCenti: Int = 300,
        quantumM: Int?,
        startDistanceM: Int = 0,
        startEnergyKcal: Int? = nil,
        incline: (Int) -> Int?
    ) -> [SimulatorEvent] {
        (0...seconds).map { second in
            var fields = TreadmillFields()
            fields.speedCenti = speedCenti
            let walkedMm = speedCenti * second * 1000 / 360
            if let quantumM {
                let metres = startDistanceM + walkedMm / 1000
                fields.distanceM = metres / quantumM * quantumM
            }
            if let value = incline(second) {
                fields.inclineDeci = .some(value)
            }
            if let startEnergyKcal {
                fields.totalEnergyKcal = startEnergyKcal + second / 15
            }
            fields.elapsedS = second
            return .treadmillData(atMs: second * 1000, bytes: TreadmillDataEncoder.encode(fields))
        }
    }

    /// Runs events through a pipeline, the way the replay transport does, and
    /// stops the session at the last event if it is still open.
    public static func run(
        _ events: [SimulatorEvent],
        configuration: SessionConfiguration = SessionConfiguration(),
        inclineIncrementDeci: Int? = nil,
        stopAtEnd: Bool = true
    ) -> (pipeline: FTMSPipeline, output: SessionOutput) {
        var pipeline = FTMSPipeline(configuration: configuration)
        pipeline.engine.inclineIncrementDeci = inclineIncrementDeci
        var output = SessionOutput()
        for event in events {
            switch event {
            case let .treadmillData(atMs, bytes):
                output.append(pipeline.treadmillData(bytes, atMs: atMs))
            case let .machineStatus(atMs, bytes):
                output.append(pipeline.machineStatus(bytes, atMs: atMs))
            case let .disconnect(atMs):
                output.append(pipeline.connectionLost(atMs: atMs))
            case .reconnect:
                break
            }
        }
        if stopAtEnd, let last = events.last?.atMs {
            output.append(pipeline.connectionLost(atMs: last))
            output.append(pipeline.engine.manualStop(atMs: last))
        }
        return (pipeline, output)
    }
}
