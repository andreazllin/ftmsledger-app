/// Where the session's metres came from.
public enum DistanceSource: String, Sendable, Equatable, CaseIterable {
    /// Every committed metre is a pad counter delta.
    case device
    /// The pad never supplied a usable counter; speed was integrated.
    case integrated
    /// Some stretches are counter deltas and some are integrated speed.
    case mixed
}

/// Session distance from the pad's Total Distance counter, with speed
/// integration to fill gaps.
///
/// The pad is authoritative when it behaves. The first counter value of a
/// connection is a baseline, never credit. A counter that sits still while the
/// belt moves is treated as quantized (the Y5 steps by 10 m), so speed is
/// integrated *provisionally* for the live display, and the next plausible
/// jump replaces that provisional stretch.
public struct DistanceAccumulator: Sendable, Equatable {
    /// A forward step is plausible up to `max(50 m, 1.5 × speed × dt)`.
    public static let plausibleFloorMm = 50_000

    public private(set) var committedMm = 0
    /// Integrated metres during a counter plateau, not yet confirmed by the pad.
    public private(set) var provisionalMm = 0
    public private(set) var baselineM: Int?
    /// The smallest forward step the counter has made.
    public private(set) var quantumM: Int?
    private var remainder = 0
    private var lastSpeedCenti = 0
    private var usedDevice = false
    private var usedIntegration = false

    /// - Parameters:
    ///   - baselineM: the last counter value seen before the session opened.
    ///   - speedCenti: the speed in effect when the session opened.
    public init(baselineM: Int? = nil, speedCenti: Int = 0) {
        self.baselineM = baselineM
        lastSpeedCenti = speedCenti
    }

    /// Committed plus provisional, for the live display.
    public var totalMm: Int { committedMm + provisionalMm }
    public var metres: Int { totalMm / 1000 }

    public var source: DistanceSource {
        switch (usedDevice, usedIntegration) {
        case (true, true): .mixed
        case (true, false): .device
        case (false, true): .integrated
        case (false, false): baselineM == nil ? .integrated : .device
        }
    }

    /// `speedCentiKmh * dtMs / 360` millimetres, with the remainder carried.
    ///
    /// 0.01 km/h for 1 ms is 0.01 × 1,000,000 mm / 3,600,000 ms = 1/360 mm.
    /// (PLAN.md section 9.3 prints `/ 36`, which is tenths of a millimetre.)
    public static func millimetres(speedCenti: Int, dtMs: Int, remainder: inout Int) -> Int {
        let numerator = speedCenti * dtMs + remainder
        remainder = numerator % 360
        return numerator / 360
    }

    /// Folds one complete record into the session.
    ///
    /// - Parameters:
    ///   - deviceM: Total Distance, when the flag was set.
    ///   - speedCenti: Instantaneous Speed, when present. Integration uses the
    ///     speed in effect over the interval, which is the previous sample's.
    ///   - dtMs: Phone time since the previous accepted sample, clamped to 0–3000 ms.
    ///   - gapMs: The same interval, unclamped. A counter that advanced across a
    ///     longer hole is checked against this.
    public mutating func add(deviceM: Int?, speedCenti: Int?, dtMs: Int, gapMs: Int) {
        let heldSpeed = lastSpeedCenti
        // A hole longer than the clamp is not filled with a straight line. Only
        // the pad's own counter can recover those metres.
        let hole = gapMs > dtMs
        let integrated = hole ? 0 : Self.millimetres(speedCenti: heldSpeed, dtMs: max(0, dtMs), remainder: &remainder)
        defer { if let speedCenti { lastSpeedCenti = speedCenti } }

        guard let device = deviceM else {
            committedMm += provisionalMm + integrated
            if provisionalMm + integrated > 0 { usedIntegration = true }
            provisionalMm = 0
            return
        }
        guard let base = baselineM else {
            baselineM = device
            provisionalMm += integrated
            return
        }

        let fastest = max(heldSpeed, speedCenti ?? 0)
        let ceilingMm = max(Self.plausibleFloorMm, fastest * max(gapMs, dtMs) / 360 * 3 / 2)

        if device == base {
            // Quantized or frozen counter. Integrate for the live display.
            provisionalMm += integrated
            return
        }

        if device > base {
            let deltaMm = (device - base) * 1000
            baselineM = device
            let stretchMm = provisionalMm + integrated
            guard deltaMm <= ceilingMm else {
                // Implausible jump: ignored, and this interval is integrated.
                commit(integratedMm: stretchMm)
                return
            }
            let quantumMm = (quantumM ?? (device - base)) * 1000
            quantumM = min(quantumM ?? (device - base), device - base)
            let difference = abs(deltaMm - stretchMm)
            let acrossHole = hole
            if acrossHole || difference <= quantumMm * 6 / 5 || difference * 5 <= stretchMm {
                committedMm += deltaMm
                provisionalMm = 0
                usedDevice = true
            } else {
                // The pad jumped by a much smaller or larger amount than was walked.
                commit(integratedMm: stretchMm)
                usedDevice = true
            }
            return
        }

        // Counter went backwards: a reset. Do not subtract.
        provisionalMm += integrated
        settle()
        if device * 1000 <= ceilingMm, device > 0 {
            committedMm += device * 1000
            usedDevice = true
        }
        baselineM = device
    }

    /// Moves the baseline without crediting anything, while the session is paused.
    public mutating func rebaseline(deviceM: Int?, speedCenti: Int?) {
        if let deviceM { baselineM = deviceM }
        if let speedCenti { lastSpeedCenti = speedCenti }
        provisionalMm = 0
        remainder = 0
    }

    /// Resolves a trailing plateau at the end of a session or at a reset.
    ///
    /// Less than one observed quantum is the pad's rounding and is dropped, so a
    /// 10 m counter stays authoritative. More than that means the counter froze,
    /// and the integrated metres are kept.
    public mutating func settle() {
        guard provisionalMm > 0 else { return }
        let toleranceMm = (quantumM ?? 0) * 1000 * 6 / 5
        if provisionalMm <= toleranceMm {
            provisionalMm = 0
        } else {
            commit(integratedMm: provisionalMm)
        }
    }

    private mutating func commit(integratedMm: Int) {
        committedMm += integratedMm
        provisionalMm = 0
        if integratedMm > 0 { usedIntegration = true }
    }
}

/// A pad counter carried as deltas from a baseline: energy, elevation.
///
/// The first value is a baseline. A forward step adds the difference. A reset
/// adds the new small counter and does not subtract.
public struct CounterDelta: Sendable, Equatable {
    public private(set) var baseline: Int?
    public private(set) var total = 0
    public private(set) var seen = false
    public let maxStep: Int

    public init(baseline: Int? = nil, maxStep: Int) {
        self.baseline = baseline
        self.maxStep = maxStep
        seen = baseline != nil
    }

    public mutating func observe(_ value: Int?) {
        guard let value else { return }
        seen = true
        defer { baseline = value }
        guard let base = baseline else { return }
        if value >= base {
            if value - base <= maxStep { total += value - base }
        } else if value <= maxStep {
            total += value
        }
    }

    public mutating func rebaseline(_ value: Int?) {
        guard let value else { return }
        seen = true
        baseline = value
    }
}
