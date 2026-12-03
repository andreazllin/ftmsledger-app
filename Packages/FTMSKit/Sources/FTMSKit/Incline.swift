/// How far the session's incline can be trusted.
public enum InclineSource: String, Sendable, Equatable, CaseIterable {
    /// The measured field moved by at least one increment. The measured series is used.
    case reported
    /// The field stayed constant, and targets were commanded or notified. The commanded series is used.
    case commanded
    /// The field stayed constant and nothing was commanded. Shown, never written as elevation.
    case unverified
    /// The inclination flag never arrived. The row is hidden.
    case unavailable
}

/// Time-weighted incline and vertical rise over a session.
///
/// Both a measured and a commanded series are kept. `source` picks which one
/// the average and the elevation come from.
public struct InclineAccumulator: Sendable, Equatable {
    /// Movement of at least this much makes the measured series `reported`.
    /// The `0x2AD5` increment when known, otherwise 0.5 %.
    public var incrementDeci: Int?
    public private(set) var fieldSeen = false
    public private(set) var commandSeen = false
    public private(set) var reportedMinDeci: Int?
    public private(set) var reportedMaxDeci: Int?
    /// The measured value in effect, `nil` after a `0x7FFF` sample.
    public private(set) var heldReportedDeci: Int?
    /// The last commanded or notified target.
    public private(set) var commandedDeci: Int?
    public private(set) var reported = Series()
    public private(set) var commanded = Series()

    public struct Series: Sendable, Equatable {
        public private(set) var weightedDeciMs = 0
        public private(set) var weightMs = 0
        public private(set) var maxDeci: Int?
        public private(set) var gainMm = 0.0
        public private(set) var lossMm = 0.0

        public var averageDeci: Int? {
            guard weightMs > 0 else { return nil }
            let half = weightMs / 2
            return weightedDeciMs >= 0 ? (weightedDeciMs + half) / weightMs : (weightedDeciMs - half) / weightMs
        }

        mutating func add(deci: Int, dtMs: Int, distanceMm: Int) {
            maxDeci = Swift.max(maxDeci ?? deci, deci)
            guard dtMs > 0 else { return }
            weightedDeciMs += deci * dtMs
            weightMs += dtMs
            let rise = Double(distanceMm) * InclineMath.verticalFactor(deci: deci)
            if rise > 0 { gainMm += rise } else { lossMm -= rise }
        }
    }

    public init(incrementDeci: Int? = nil, commandedDeci: Int? = nil) {
        self.incrementDeci = incrementDeci
        self.commandedDeci = commandedDeci
    }

    /// Folds one sample.
    ///
    /// The interval that ends at this sample uses the incline in effect over it,
    /// which is the previous sample's (zero-order hold). Only moving intervals
    /// count: incline changed while stopped adds nothing.
    ///
    /// - Parameters:
    ///   - fieldPresent: flag bit 3 was set.
    ///   - reportedDeci: the measured value, `nil` for `0x7FFF`.
    ///   - movingDtMs: the interval, or 0 when the belt was not moving.
    ///   - distanceMm: belt distance covered over the interval.
    public mutating func observe(fieldPresent: Bool, reportedDeci: Int?, movingDtMs: Int, distanceMm: Int) {
        let distance = max(0, distanceMm)
        if let held = heldReportedDeci {
            reported.add(deci: held, dtMs: movingDtMs, distanceMm: distance)
        }
        if let target = commandedDeci ?? heldReportedDeci {
            commanded.add(deci: target, dtMs: movingDtMs, distanceMm: distance)
        }
        guard fieldPresent else { return }
        fieldSeen = true
        heldReportedDeci = reportedDeci
        if let value = reportedDeci {
            reportedMinDeci = min(reportedMinDeci ?? value, value)
            reportedMaxDeci = max(reportedMaxDeci ?? value, value)
            // A zero interval only records the maximum.
            reported.add(deci: value, dtMs: 0, distanceMm: 0)
        }
    }

    /// A successful Set Target Inclination, or a `0x2ADA` opcode `0x06`.
    public mutating func command(deci: Int) {
        commandSeen = true
        commandedDeci = deci
    }

    public var moved: Bool {
        guard let low = reportedMinDeci, let high = reportedMaxDeci else { return false }
        return high - low >= (incrementDeci.flatMap { $0 > 0 ? $0 : nil } ?? 5)
    }

    public var source: InclineSource {
        guard fieldSeen else { return .unavailable }
        if moved { return .reported }
        return commandSeen ? .commanded : .unverified
    }

    private var chosen: Series? {
        switch source {
        case .reported, .unverified: reported
        case .commanded: commanded
        case .unavailable: nil
        }
    }

    /// Time-weighted over moving time. The unverified 0 % stays 0 %, not hidden.
    public var averageDeci: Int? {
        guard let chosen else { return nil }
        return chosen.averageDeci ?? (source == .unverified || source == .reported ? heldReportedDeci : nil)
    }

    public var maxDeci: Int? { chosen?.maxDeci }

    /// Elevation only for `reported` or `commanded`.
    public var elevationGainMm: Int? {
        guard source == .reported || source == .commanded, let chosen else { return nil }
        return Int(chosen.gainMm.rounded())
    }

    public var elevationLossMm: Int? {
        guard source == .reported || source == .commanded, let chosen else { return nil }
        return Int(chosen.lossMm.rounded())
    }
}

public enum InclineMath {
    /// `sin(atan(grade))`, written as `g / √(1 + g²)` so FTMSKit needs no libm.
    /// At 15 % this is about 0.148: the vertical component along the deck,
    /// not the rise/run approximation of 0.15.
    public static func verticalFactor(deci: Int) -> Double {
        let grade = Double(deci) / 1000
        return grade / (1 + grade * grade).squareRoot()
    }
}
