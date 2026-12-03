import CoreTransferable
import FTMSKit
import Foundation
import SwiftData
import UniformTypeIdentifiers

/// One exported walk. CSV has one row per walk; JSON is an array of these,
/// with `samples` when a single walk is exported.
struct ExportedWalk: Codable, Equatable {
    struct Sample: Codable, Equatable {
        var at: String
        var speed_kmh: Double?
        var distance_m: Int
        var incline_percent: Double?
        var commanded_incline_percent: Double?
        var heart_rate: Int?
    }

    var id: UUID
    var started_at_iso: String
    var ended_at_iso: String?
    /// Three decimals, produced from integer metres, so a round trip keeps every metre.
    var distance_km: String
    var moving_time_s: Int
    var elapsed_time_s: Int
    var avg_speed_time_weighted_kmh: Double
    var avg_speed_from_distance_kmh: Double
    var max_speed_kmh: Double
    var avg_incline_percent: Double?
    var max_incline_percent: Double?
    var incline_source: String
    var elevation_gain_m: Double?
    var energy_kcal: Int?
    var distance_source: String
    var source: String
    var notes: String
    var samples: [Sample]?

    static let csvHeader = "id,started_at_iso,ended_at_iso,distance_km,moving_time_s,elapsed_time_s,avg_speed_time_weighted_kmh,avg_speed_from_distance_kmh,max_speed_kmh,avg_incline_percent,max_incline_percent,incline_source,elevation_gain_m,energy_kcal,distance_source,source,notes"

    var distanceM: Int? {
        let parts = distance_km.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = Int(parts.first ?? "") else { return nil }
        guard parts.count > 1 else { return whole * 1000 }
        let fraction = String(parts[1].prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
        return whole * 1000 + (Int(fraction) ?? 0)
    }
}

enum Exchange {
    /// ISO 8601 in the local offset.
    static var iso: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }

    static func kilometres(_ metres: Int) -> String {
        "\(metres / 1000).\(String(format: "%03d", metres % 1000))"
    }

    @MainActor
    static func exported(_ session: WalkSession, includeSamples: Bool) -> ExportedWalk {
        func kmh(_ centi: Int) -> Double { Double(centi) / 100 }
        func percent(_ deci: Int?) -> Double? { deci.map { Double($0) / 10 } }
        let trusted = session.inclineSource == .reported || session.inclineSource == .commanded
        return ExportedWalk(
            id: session.id,
            started_at_iso: iso.string(from: session.startedAt),
            ended_at_iso: session.endedAt.map(iso.string),
            distance_km: kilometres(session.distanceM),
            moving_time_s: session.movingTimeMs / 1000,
            elapsed_time_s: session.elapsedTimeMs / 1000,
            avg_speed_time_weighted_kmh: kmh(session.avgSpeedTimeWeightedCenti),
            avg_speed_from_distance_kmh: kmh(session.avgSpeedFromDistanceCenti),
            max_speed_kmh: kmh(session.maxSpeedCenti),
            avg_incline_percent: percent(session.avgInclineDeci),
            max_incline_percent: percent(session.maxInclineDeci),
            incline_source: session.inclineSourceRaw,
            elevation_gain_m: trusted ? session.elevationGainMm.map { Double($0) / 1000 } : nil,
            energy_kcal: session.energyKcal,
            distance_source: session.distanceSourceRaw,
            source: session.sourceRaw,
            notes: session.notes,
            samples: includeSamples ? session.samples.sorted { $0.monoMs < $1.monoMs }.map { sample in
                ExportedWalk.Sample(
                    at: iso.string(from: sample.recordedAt),
                    speed_kmh: sample.speedCenti.map(kmh),
                    distance_m: sample.distanceM,
                    incline_percent: percent(sample.inclineDeci),
                    commanded_incline_percent: percent(sample.commandedInclineDeci),
                    heart_rate: sample.heartRate
                )
            } : nil
        )
    }

    // MARK: CSV

    @MainActor
    static func csv(_ sessions: [WalkSession]) -> String {
        var lines = [ExportedWalk.csvHeader]
        for walk in sessions.map({ exported($0, includeSamples: false) }) {
            let cells: [String?] = [
                walk.id.uuidString, walk.started_at_iso, walk.ended_at_iso, walk.distance_km,
                String(walk.moving_time_s), String(walk.elapsed_time_s),
                number(walk.avg_speed_time_weighted_kmh), number(walk.avg_speed_from_distance_kmh), number(walk.max_speed_kmh),
                walk.avg_incline_percent.map(number), walk.max_incline_percent.map(number), walk.incline_source,
                walk.elevation_gain_m.map(number), walk.energy_kcal.map(String.init),
                walk.distance_source, walk.source, walk.notes,
            ]
            // Empty incline, elevation, and energy cells stay empty. They are not zero.
            lines.append(cells.map { escape($0 ?? "") }.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func parseCSV(_ text: String) -> [ExportedWalk] {
        let rows = csvRows(text)
        guard let header = rows.first, header.joined(separator: ",") == ExportedWalk.csvHeader else { return [] }
        return rows.dropFirst().compactMap { cells in
            guard cells.count == 17, let id = UUID(uuidString: cells[0]) else { return nil }
            func optional(_ value: String) -> String? { value.isEmpty ? nil : value }
            return ExportedWalk(
                id: id,
                started_at_iso: cells[1],
                ended_at_iso: optional(cells[2]),
                distance_km: cells[3],
                moving_time_s: Int(cells[4]) ?? 0,
                elapsed_time_s: Int(cells[5]) ?? 0,
                avg_speed_time_weighted_kmh: Double(cells[6]) ?? 0,
                avg_speed_from_distance_kmh: Double(cells[7]) ?? 0,
                max_speed_kmh: Double(cells[8]) ?? 0,
                avg_incline_percent: optional(cells[9]).flatMap(Double.init),
                max_incline_percent: optional(cells[10]).flatMap(Double.init),
                incline_source: cells[11],
                elevation_gain_m: optional(cells[12]).flatMap(Double.init),
                energy_kcal: optional(cells[13]).flatMap(Int.init),
                distance_source: cells[14],
                source: cells[15],
                notes: cells[16],
                samples: nil
            )
        }
    }

    // MARK: JSON

    @MainActor
    static func json(_ sessions: [WalkSession]) -> Data {
        let walks = sessions.map { exported($0, includeSamples: sessions.count == 1) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(walks)) ?? Data("[]".utf8)
    }

    static func parseJSON(_ data: Data) -> [ExportedWalk] {
        (try? JSONDecoder().decode([ExportedWalk].self, from: data)) ?? []
    }

    static func parse(_ data: Data) -> [ExportedWalk] {
        let json = parseJSON(data)
        if !json.isEmpty { return json }
        return parseCSV(String(decoding: data, as: UTF8.self))
    }

    // MARK: Import

    /// Walks whose id already exists. They are only replaced when the owner confirms.
    @MainActor
    static func conflicts(_ walks: [ExportedWalk], in context: ModelContext) -> [ExportedWalk] {
        let existing = Set(WalkStore.sessions(in: context).map(\.id))
        return walks.filter { existing.contains($0.id) }
    }

    @MainActor
    @discardableResult
    static func importWalks(_ walks: [ExportedWalk], replacingExisting: Bool, into context: ModelContext) -> Int {
        let existing = Dictionary(WalkStore.sessions(in: context).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var count = 0
        for walk in walks {
            guard let started = iso.date(from: walk.started_at_iso), let metres = walk.distanceM else { continue }
            if let current = existing[walk.id] {
                guard replacingExisting else { continue }
                context.delete(current)
            }
            let session = WalkSession(id: walk.id, source: WalkSource(rawValue: walk.source) ?? .ble, startedAt: started)
            session.status = .completed
            session.endedAt = walk.ended_at_iso.flatMap(iso.date)
            session.distanceM = metres
            session.movingTimeMs = walk.moving_time_s * 1000
            session.elapsedTimeMs = walk.elapsed_time_s * 1000
            session.avgSpeedTimeWeightedCenti = Int((walk.avg_speed_time_weighted_kmh * 100).rounded())
            session.avgSpeedFromDistanceCenti = Int((walk.avg_speed_from_distance_kmh * 100).rounded())
            session.maxSpeedCenti = Int((walk.max_speed_kmh * 100).rounded())
            session.avgInclineDeci = walk.avg_incline_percent.map { Int(($0 * 10).rounded()) }
            session.maxInclineDeci = walk.max_incline_percent.map { Int(($0 * 10).rounded()) }
            session.inclineSourceRaw = walk.incline_source
            session.elevationGainMm = walk.elevation_gain_m.map { Int(($0 * 1000).rounded()) }
            session.energyKcal = walk.energy_kcal
            session.distanceSourceRaw = walk.distance_source
            session.notes = walk.notes
            context.insert(session)
            for (index, sample) in (walk.samples ?? []).enumerated() {
                let row = WalkSample(SessionSample(
                    monoMs: index * 1000,
                    speedCenti: sample.speed_kmh.map { Int(($0 * 100).rounded()) },
                    distanceM: sample.distance_m,
                    inclineDeci: sample.incline_percent.map { Int(($0 * 10).rounded()) },
                    rampAngleDeci: nil,
                    commandedInclineDeci: sample.commanded_incline_percent.map { Int(($0 * 10).rounded()) },
                    heartRateBPM: sample.heart_rate,
                    deviceDistanceM: nil,
                    deviceElapsedS: nil,
                    deviceEnergyKcal: nil,
                    flags: 0,
                    moving: true
                ))
                row.recordedAt = iso.date(from: sample.at) ?? started
                context.insert(row)
                row.session = session
            }
            count += 1
        }
        try? context.save()
        return count
    }

    // MARK: CSV helpers

    private static func number(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func escape(_ cell: String) -> String {
        guard cell.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return cell }
        return "\"" + cell.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var quoted = false
        var iterator = text.makeIterator()
        var pending: Character?
        while let character = pending ?? iterator.next() {
            pending = nil
            if quoted {
                if character == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { cell.append("\"") } else { quoted = false; pending = next }
                    } else {
                        quoted = false
                    }
                } else {
                    cell.append(character)
                }
                continue
            }
            switch character {
            case "\"": quoted = true
            case ",": row.append(cell); cell = ""
            case "\n", "\r\n", "\r":
                row.append(cell); cell = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            default: cell.append(character)
            }
        }
        if !cell.isEmpty || !row.isEmpty {
            row.append(cell)
            rows.append(row)
        }
        return rows
    }
}

/// A file for `ShareLink`.
struct ExportFile: Transferable {
    enum Format {
        case csv, json
    }

    var name: String
    var format: Format
    var data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { $0.data }
            .exportingCondition { $0.format == .csv }
            .suggestedFileName { $0.name + ".csv" }
        DataRepresentation(exportedContentType: .json) { $0.data }
            .exportingCondition { $0.format == .json }
            .suggestedFileName { $0.name + ".json" }
    }

    @MainActor
    static func csv(_ sessions: [WalkSession], name: String) -> ExportFile {
        ExportFile(name: name, format: .csv, data: Data(Exchange.csv(sessions).utf8))
    }

    @MainActor
    static func json(_ sessions: [WalkSession], name: String) -> ExportFile {
        ExportFile(name: name, format: .json, data: Exchange.json(sessions))
    }
}
