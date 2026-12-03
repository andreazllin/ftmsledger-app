/// One captured GATT value: phone wall-clock time of day, the characteristic,
/// and the bytes.
public struct CaptureLine: Sendable, Equatable {
    /// Milliseconds since local midnight.
    public var msOfDay: Int
    /// A 16-bit UUID string such as `2ACD`, or `>2AD9` for a write the phone sent.
    public var characteristic: String
    public var bytes: [UInt8]

    public init(msOfDay: Int, characteristic: String, bytes: [UInt8]) {
        self.msOfDay = msOfDay
        self.characteristic = characteristic
        self.bytes = bytes
    }

    public var isWrite: Bool { characteristic.hasPrefix(">") }
}

/// The text format of `Fixtures/*.txt` and of the app's pad recordings.
///
/// ```
/// # comment
/// 12:43:07.380 8C04C800FE0600000000008F000000001609        (Treadmill Data)
/// 12:43:07.512 2ADA 0201                                    (any characteristic)
/// 12:43:08.004 >2AD9 00                                     (a write the phone sent)
/// ```
///
/// Two columns mean Treadmill Data (`2ACD`), the shape of the December fixture.
public enum CaptureFile {
    public static func parse(_ text: String) -> [CaptureLine] {
        var lines: [CaptureLine] = []
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 2, let time = parseTime(fields[0]) else { continue }
            let characteristic: String
            let hex: String
            if fields.count == 2 {
                characteristic = FTMSUUID.treadmillData
                hex = fields[1]
            } else {
                characteristic = fields[1].uppercased()
                hex = fields[2...].joined()
            }
            guard let bytes = Hex.bytes(hex) else { continue }
            lines.append(CaptureLine(msOfDay: time, characteristic: characteristic, bytes: bytes))
        }
        return lines
    }

    /// Writes the three-column form. `header` lines are prefixed with `# `.
    public static func format(_ lines: [CaptureLine], header: [String] = []) -> String {
        var output = header.map { "# " + $0 }
        for line in lines {
            output.append("\(timeString(line.msOfDay)) \(line.characteristic) \(Hex.string(line.bytes, separator: ""))")
        }
        return output.joined(separator: "\n") + "\n"
    }

    /// Notifications the replay can feed back: Treadmill Data and Machine Status,
    /// timed from the first line. Writes and one-off reads are left out.
    public static func events(_ lines: [CaptureLine]) -> [SimulatorEvent] {
        guard let first = lines.first?.msOfDay else { return [] }
        return lines.compactMap { line in
            var offset = line.msOfDay - first
            if offset < 0 { offset += 86_400_000 } // crossed midnight
            switch line.characteristic {
            case FTMSUUID.treadmillData: return .treadmillData(atMs: offset, bytes: line.bytes)
            case FTMSUUID.machineStatus: return .machineStatus(atMs: offset, bytes: line.bytes)
            default: return nil
            }
        }
    }

    public static func timeString(_ msOfDay: Int) -> String {
        let ms = ((msOfDay % 86_400_000) + 86_400_000) % 86_400_000
        return pad(ms / 3_600_000, 2) + ":" + pad(ms / 60_000 % 60, 2) + ":" + pad(ms / 1000 % 60, 2) + "." + pad(ms % 1000, 3)
    }

    static func parseTime(_ text: String) -> Int? {
        let clock = text.split(separator: ":")
        guard clock.count == 3 else { return nil }
        let seconds = clock[2].split(separator: ".")
        guard let hours = Int(clock[0]), let minutes = Int(clock[1]), let whole = seconds.first.flatMap({ Int($0) }) else { return nil }
        var millis = 0
        if seconds.count > 1 {
            let digits = String(seconds[1].prefix(3))
            millis = (Int(digits) ?? 0) * [100, 10, 1][max(0, digits.count - 1)]
        }
        return ((hours * 60 + minutes) * 60 + whole) * 1000 + millis
    }

    private static func pad(_ value: Int, _ width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}
