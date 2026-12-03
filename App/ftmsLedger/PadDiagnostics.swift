import Foundation
import FTMSKit

/// What this connection has read from the pad, for the pad check and the
/// real-device checklist. Values, not logs: nothing here leaves the phone
/// unless the owner shares a recording.
struct PadDiagnostics: Equatable {
    struct StatusEntry: Identifiable, Equatable {
        let id = UUID()
        var date: Date
        var status: MachineStatus
        var bytes: [UInt8]
    }

    var featureBytes: [UInt8]?
    var speedRangeBytes: [UInt8]?
    var inclinationRangeBytes: [UInt8]?
    var rangeReadFailed: Set<String> = []
    var deviceInformation: [String: String] = [:]
    var trainingStatus: TrainingStatus?
    var statusLog: [StatusEntry] = []
    var notificationCount = 0
    var parseErrorCount = 0
    var lastTreadmillBytes: [UInt8]?
    var lastBadPayload: [UInt8]?
    var reportedInclineMinDeci: Int?
    var reportedInclineMaxDeci: Int?

    var features: FitnessMachineFeatures? { featureBytes.flatMap { try? FitnessMachineFeatures.parse($0) } }
    var speedRange: SpeedRange? { speedRangeBytes.flatMap { try? SpeedRange.parse($0) } }
    var inclinationRange: InclinationRange? { inclinationRangeBytes.flatMap { try? InclinationRange.parse($0) } }

    mutating func noteIncline(_ deci: Int?) {
        guard let deci else { return }
        reportedInclineMinDeci = min(reportedInclineMinDeci ?? deci, deci)
        reportedInclineMaxDeci = max(reportedInclineMaxDeci ?? deci, deci)
    }

    mutating func noteStatus(_ bytes: [UInt8]) {
        guard let status = try? MachineStatus.parse(bytes) else { return }
        statusLog.insert(StatusEntry(date: .now, status: status, bytes: bytes), at: 0)
        if statusLog.count > 30 { statusLog.removeLast() }
    }
}

/// One line of control-point traffic, shown in the bring-up.
struct ControlLogEntry: Identifiable, Equatable {
    let id = UUID()
    var date: Date
    var text: String
}

/// Items of the real-device checklist (PLAN.md 13.3) the owner confirms by eye.
enum PadCheckItem: String, CaseIterable, Identifiable {
    case stopBehaviour
    case remoteInclineCaptured
    case consoleComparison
    case reconnectWithoutDoubling
    case officialAppReleased

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stopBehaviour: "Stopped the belt and noted whether distance keeps counting, freezes, disappears, or resets"
        case .remoteInclineCaptured: "Changed incline with the remote across several steps and back to 0 % while recording"
        case .consoleComparison: "10-minute walk within 1 % of the pad console, or the gap is the 10 m step"
        case .reconnectWithoutDoubling: "Walked out of range and back; the walk resumed without a doubled total"
        case .officialAppReleased: "Force-quit the official app and the pad accepted ftmsLedger"
        }
    }
}

extension Pad {
    var checkedItems: Set<String> {
        get { Set(checklistRaw.split(separator: ",").map(String.init)) }
        set { checklistRaw = newValue.sorted().joined(separator: ",") }
    }
}

/// Recordings live in Documents/Recordings, visible in the Files app.
enum Recordings {
    static var directory: URL {
        let url = URL.documentsDirectory.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func list() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return urls.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func msOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        Int((date.timeIntervalSince(calendar.startOfDay(for: date)) * 1000).rounded())
    }

    static func save(_ lines: [CaptureLine], header: [String], date: Date = .now) -> URL? {
        let stamp = date.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let url = directory.appendingPathComponent("pad-\(stamp.replacingOccurrences(of: ":", with: "")).txt")
        let text = CaptureFile.format(lines, header: header)
        return (try? text.write(to: url, atomically: true, encoding: .utf8)) == nil ? nil : url
    }
}
