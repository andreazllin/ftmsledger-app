/// Supported Speed Range (`0x2AD4`): three `UInt16` values in 0.01 km/h.
public struct SpeedRange: Sendable, Equatable {
    public var minimumCenti: Int
    public var maximumCenti: Int
    public var incrementCenti: Int
    /// `true` when the values come from the Y5 listing rather than from the pad.
    public var isPublishedFallback: Bool

    public init(minimumCenti: Int, maximumCenti: Int, incrementCenti: Int, isPublishedFallback: Bool = false) {
        self.minimumCenti = minimumCenti
        self.maximumCenti = maximumCenti
        self.incrementCenti = incrementCenti
        self.isPublishedFallback = isPublishedFallback
    }

    public static func parse(_ bytes: [UInt8]) throws(FTMSParseError) -> SpeedRange {
        guard bytes.count >= 6 else { throw .tooShort(needed: 6, available: bytes.count) }
        var reader = ByteReader(bytes)
        return SpeedRange(
            minimumCenti: Int(try reader.u16("minimum speed")),
            maximumCenti: Int(try reader.u16("maximum speed")),
            incrementCenti: Int(try reader.u16("minimum increment"))
        )
    }

    /// The HomeFitnessCode Y5 EU listing: 1.0–10.0 km/h. Used only after a
    /// present characteristic fails to read twice, and labelled as such.
    public static let publishedY5 = SpeedRange(minimumCenti: 100, maximumCenti: 1000, incrementCenti: 10, isPublishedFallback: true)

    /// Snaps to the increment above the minimum, or `nil` when outside the range.
    public func validated(_ centi: Int) -> Int? {
        guard centi >= minimumCenti, centi <= maximumCenti else { return nil }
        return RangeMath.snap(centi, minimum: minimumCenti, maximum: maximumCenti, increment: incrementCenti)
    }
}

/// Supported Inclination Range (`0x2AD5`): three `Int16` values in 0.1 percent.
public struct InclinationRange: Sendable, Equatable {
    public var minimumDeci: Int
    public var maximumDeci: Int
    public var incrementDeci: Int
    public var isPublishedFallback: Bool

    public init(minimumDeci: Int, maximumDeci: Int, incrementDeci: Int, isPublishedFallback: Bool = false) {
        self.minimumDeci = minimumDeci
        self.maximumDeci = maximumDeci
        self.incrementDeci = incrementDeci
        self.isPublishedFallback = isPublishedFallback
    }

    public static func parse(_ bytes: [UInt8]) throws(FTMSParseError) -> InclinationRange {
        guard bytes.count >= 6 else { throw .tooShort(needed: 6, available: bytes.count) }
        var reader = ByteReader(bytes)
        return InclinationRange(
            minimumDeci: Int(try reader.s16("minimum inclination")),
            maximumDeci: Int(try reader.s16("maximum inclination")),
            incrementDeci: Int(try reader.u16("minimum increment"))
        )
    }

    /// The HomeFitnessCode Y5 EU listing: 0–15 %. The step is not published,
    /// so the fallback uses 0.5 %.
    public static let publishedY5 = InclinationRange(minimumDeci: 0, maximumDeci: 150, incrementDeci: 5, isPublishedFallback: true)

    public func validated(_ deci: Int) -> Int? {
        guard deci >= minimumDeci, deci <= maximumDeci else { return nil }
        return RangeMath.snap(deci, minimum: minimumDeci, maximum: maximumDeci, increment: incrementDeci)
    }
}

enum RangeMath {
    static func snap(_ value: Int, minimum: Int, maximum: Int, increment: Int) -> Int {
        guard increment > 0 else { return value }
        let steps = (value - minimum + increment / 2) / increment
        return min(maximum, minimum + steps * increment)
    }
}
