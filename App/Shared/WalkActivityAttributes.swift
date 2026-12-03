import ActivityKit
import Foundation

/// The Live Activity for a walk in progress. The app updates it from the
/// foreground; it does not run Bluetooth. A suspended app lets the content go
/// stale, which is the honest state.
struct WalkActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var distanceM: Int
        var speedCenti: Int
        var movingTimeMs: Int
        /// `nil` when the pad never sent the inclination field.
        var inclineDeci: Int?
        var paused: Bool
    }

    var padName: String
    var unitSymbol: String
    var metresPerUnit: Double
    var speedSymbol: String
    /// km/h → display unit.
    var speedFactor: Double
}

extension WalkActivityAttributes {
    func distance(_ state: ContentState) -> String {
        (Double(state.distanceM) / metresPerUnit).formatted(.number.precision(.fractionLength(2)))
    }

    func speed(_ state: ContentState) -> String {
        "\((Double(state.speedCenti) / 100 * speedFactor).formatted(.number.precision(.fractionLength(1)))) \(speedSymbol)"
    }

    func movingTime(_ state: ContentState) -> String {
        let total = state.movingTimeMs / 1000
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }

    func incline(_ state: ContentState) -> String? {
        state.inclineDeci.map { "\((Double($0) / 10).formatted(.number.precision(.fractionLength(1)))) %" }
    }
}
