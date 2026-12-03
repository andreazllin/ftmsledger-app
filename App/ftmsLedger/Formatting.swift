import Foundation
import FTMSKit

/// Display strings. Stored values stay in metres and centi-km/h; the unit is
/// a preference. The pad's own speed field is km/h either way.
enum Fmt {
    static let metresPerMile = 1609.344

    static func distanceValue(_ metres: Int, _ unit: DistanceUnit) -> Double {
        switch unit {
        case .kilometres: Double(metres) / 1000
        case .miles: Double(metres) / metresPerMile
        }
    }

    /// Two decimals: 0.01 km is 10 m.
    static func distanceNumber(_ metres: Int, _ unit: DistanceUnit) -> String {
        distanceValue(metres, unit).formatted(.number.precision(.fractionLength(2)))
    }

    static func distance(_ metres: Int, _ unit: DistanceUnit) -> String {
        "\(distanceNumber(metres, unit)) \(unit.symbol)"
    }

    static func spokenDistance(_ metres: Int, _ unit: DistanceUnit) -> String {
        "\(distanceNumber(metres, unit)) \(unit.spokenName)"
    }

    static func speedValue(_ centi: Int, _ unit: DistanceUnit) -> Double {
        let kmh = Double(centi) / 100
        return unit == .kilometres ? kmh : kmh * 1000 / metresPerMile
    }

    static func speed(_ centi: Int, _ unit: DistanceUnit) -> String {
        "\(speedValue(centi, unit).formatted(.number.precision(.fractionLength(1)))) \(unit.speedSymbol)"
    }

    static func duration(_ ms: Int) -> String {
        let total = max(0, ms / 1000)
        let hours = total / 3600
        let minutes = total / 60 % 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }

    static func incline(_ deci: Int) -> String {
        "\((Double(deci) / 10).formatted(.number.precision(.fractionLength(1)))) %"
    }

    static func elevation(_ mm: Int) -> String {
        Measurement(value: Double(mm) / 1000, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
    }

    static func inclineSourceLabel(_ source: InclineSource) -> String {
        switch source {
        case .reported: "Reported by the pad"
        case .commanded: "Commanded"
        case .unverified: "Not checked against the remote"
        case .unavailable: "Not sent by the pad"
        }
    }

    static func distanceSourceLabel(_ source: DistanceSource) -> String {
        switch source {
        case .device: "Pad counter"
        case .integrated: "Integrated from speed"
        case .mixed: "Pad counter and integrated speed"
        }
    }
}

extension DistanceUnit {
    var symbol: String { self == .kilometres ? "km" : "mi" }
    var speedSymbol: String { self == .kilometres ? "km/h" : "mph" }
    var spokenName: String { self == .kilometres ? "kilometres" : "miles" }
    var title: String { self == .kilometres ? "Kilometres" : "Miles" }
}
