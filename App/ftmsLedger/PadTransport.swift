import Foundation
import FTMSKit

/// The phone's monotonic clock, in milliseconds since launch, and its anchor to
/// wall time. `ContinuousClock` is the session clock; the pad's elapsed counter
/// is only a cross-check.
enum MonotonicClock {
    private static let origin = ContinuousClock.now
    private static let originDate = Date()

    static func nowMs() -> Int {
        let duration = origin.duration(to: .now)
        return Int(duration.components.seconds) * 1000 + Int(duration.components.attoseconds / 1_000_000_000_000_000)
    }

    static func date(forMs ms: Int) -> Date {
        originDate.addingTimeInterval(Double(ms) / 1000)
    }
}

enum PadLinkState: Equatable {
    case idle
    case unauthorized
    case poweredOff
    case unsupported
    case scanning
    case connecting
    case connected
    case reconnecting
    case outOfRange
}

struct DiscoveredPad: Identifiable, Equatable {
    let id: UUID
    var name: String
    var advertisement: AdvertisementSummary
    var rank: Int { PadDetector.rank(advertisement) }
    var advertisesFTMS: Bool { PadDetector.advertisesFitnessMachine(advertisement) }
    var looksLikeY5: Bool { PadDetector.containsY5Marker(advertisement) }
}

enum PadEvent {
    case state(PadLinkState)
    case discovered([DiscoveredPad])
    case connected(id: UUID, name: String)
    case treadmillData([UInt8], atMs: Int)
    case machineStatus([UInt8], atMs: Int)
    case trainingStatus([UInt8], atMs: Int)
    case feature([UInt8])
    case speedRange([UInt8])
    case inclinationRange([UInt8])
    /// A present range characteristic failed to read after one retry.
    case rangeReadFailed(characteristic: String)
    case deviceInformation(characteristic: String, value: String)
    /// `0x1826` was missing after connect. The UUIDs that were seen.
    case rejected(serviceUUIDs: [String])
    case disconnected(atMs: Int, unexpected: Bool)
    case replayFinished(atMs: Int)
    /// Indications on `0x2AD9` were turned on or off.
    case controlIndications(enabled: Bool)
    case controlPointIndication([UInt8], atMs: Int)
    /// The write itself failed, for example with ATT `0xFE` Procedure Already in Progress.
    case controlWriteFailed(String)
}

/// A live peripheral or a captured replay. The Walk tab only sees this.
@MainActor
protocol PadTransport: AnyObject {
    var onEvent: ((PadEvent) -> Void)? { get set }
    /// Creates the central, which presents the Bluetooth prompt the first time.
    func activate()
    func startScan(showAll: Bool)
    func stopScan()
    func connect(_ id: UUID)
    /// `retrievePeripherals(withIdentifiers:)` first, then a short scan for the name.
    func reconnect(id: UUID, name: String)
    func disconnect()
    /// Control phase only: indications on `0x2AD9`, required before any write.
    func setControlIndications(_ enabled: Bool)
    /// Control phase only: a write with response to `0x2AD9`. Bytes come from `BeltController`.
    func writeControlPoint(_ bytes: [UInt8])
}

/// Feeds simulator events, including the captured Y5 payloads, on a timer.
/// It writes nothing anywhere: practice replays never touch a control point.
@MainActor
final class ReplayPadTransport: PadTransport {
    static let padIdentifier = UUID(uuidString: "00000000-0000-4000-8000-0000000000F5")!

    var onEvent: ((PadEvent) -> Void)?
    let title: String
    private let events: [SimulatorEvent]
    /// 1 is real time. UI tests run faster.
    let speed: Double
    private var task: Task<Void, Never>?
    private var startMs = 0

    init(scenario: SimulatorScenario, speed: Double = 1) {
        title = scenario.title
        events = scenario.events()
        self.speed = max(0.1, speed)
    }

    /// Replays a recording made on the pad (see `CaptureFile`).
    init(events: [SimulatorEvent], title: String, speed: Double = 1) {
        self.title = title
        self.events = events
        self.speed = max(0.1, speed)
    }

    var padName: String { "Practice pad" }

    /// The replay's own timeline, which runs `speed` times faster than the phone.
    var virtualNowMs: Int {
        startMs + Int(Double(MonotonicClock.nowMs() - startMs) * speed)
    }

    func activate() {
        onEvent?(.state(.idle))
    }

    func startScan(showAll: Bool) {
        onEvent?(.state(.scanning))
        let ad = AdvertisementSummary(
            name: padName,
            serviceUUIDs: [FTMSUUID.fitnessMachineService],
            manufacturerData: Hex.bytes("4B1300CB38E6535041585632574C"),
            fitnessMachineServiceData: [0x01, 0x01, 0x00],
            rssi: -50
        )
        onEvent?(.discovered([DiscoveredPad(id: Self.padIdentifier, name: padName, advertisement: ad)]))
    }

    func stopScan() {}

    /// Practice replays never write the control point, so indications stay off.
    func setControlIndications(_ enabled: Bool) {}
    func writeControlPoint(_ bytes: [UInt8]) {}

    func connect(_ id: UUID) {
        start()
    }

    func reconnect(id: UUID, name: String) {
        start()
    }

    func disconnect() {
        task?.cancel()
        task = nil
        onEvent?(.disconnected(atMs: MonotonicClock.nowMs(), unexpected: false))
        onEvent?(.state(.idle))
    }

    private func start() {
        task?.cancel()
        onEvent?(.state(.connecting))
        onEvent?(.connected(id: Self.padIdentifier, name: padName))
        onEvent?(.state(.connected))
        startMs = MonotonicClock.nowMs()
        let events = events
        let base = startMs
        let speed = speed
        task = Task { @MainActor [weak self] in
            let first = events.first?.atMs ?? 0
            for event in events {
                let virtualOffset = event.atMs - first
                let due = base + Int(Double(virtualOffset) / speed)
                let wait = due - MonotonicClock.nowMs()
                if wait > 0 {
                    try? await Task.sleep(for: .milliseconds(wait))
                }
                guard !Task.isCancelled, let self else { return }
                let at = base + virtualOffset
                switch event {
                case let .treadmillData(_, bytes):
                    self.onEvent?(.treadmillData(bytes, atMs: at))
                case let .machineStatus(_, bytes):
                    self.onEvent?(.machineStatus(bytes, atMs: at))
                case .disconnect:
                    self.onEvent?(.disconnected(atMs: at, unexpected: true))
                    self.onEvent?(.state(.reconnecting))
                case .reconnect:
                    self.onEvent?(.state(.connected))
                }
            }
            guard !Task.isCancelled, let self else { return }
            let end = base + ((events.last?.atMs ?? first) - first)
            self.onEvent?(.replayFinished(atMs: end))
        }
    }
}
