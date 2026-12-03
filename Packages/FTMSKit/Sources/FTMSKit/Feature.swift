/// Fitness Machine Feature (`0x2ACC`): two little-endian `UInt32` masks.
///
/// The masks decide which controls to offer. They never make the parser skip
/// a field that a Treadmill Data notification actually flags.
public struct FitnessMachineFeatures: Sendable, Equatable {
    public var machine: UInt32
    public var target: UInt32

    public init(machine: UInt32, target: UInt32) {
        self.machine = machine
        self.target = target
    }

    public static func parse(_ bytes: [UInt8]) throws(FTMSParseError) -> FitnessMachineFeatures {
        guard bytes.count >= 8 else { throw .tooShort(needed: 8, available: bytes.count) }
        var reader = ByteReader(bytes)
        return FitnessMachineFeatures(machine: try reader.u32("machine features"), target: try reader.u32("target features"))
    }

    public var averageSpeed: Bool { machine & (1 << 0) != 0 }
    public var totalDistance: Bool { machine & (1 << 2) != 0 }
    public var inclination: Bool { machine & (1 << 3) != 0 }
    public var elevationGain: Bool { machine & (1 << 4) != 0 }
    public var expendedEnergy: Bool { machine & (1 << 9) != 0 }
    public var heartRate: Bool { machine & (1 << 10) != 0 }
    public var elapsedTime: Bool { machine & (1 << 12) != 0 }
    public var remainingTime: Bool { machine & (1 << 13) != 0 }

    /// Required before any speed control.
    public var speedTarget: Bool { target & (1 << 0) != 0 }
    /// Required before any incline control.
    public var inclinationTarget: Bool { target & (1 << 1) != 0 }
}
