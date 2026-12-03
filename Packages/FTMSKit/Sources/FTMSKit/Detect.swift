/// What the scanner saw in one advertisement, without CoreBluetooth types.
public struct AdvertisementSummary: Sendable, Equatable {
    public var name: String?
    /// 16-bit or 128-bit UUID strings, as `CBUUID.uuidString` prints them.
    public var serviceUUIDs: [String]
    public var manufacturerData: [UInt8]?
    /// Service data for `0x1826`, when present.
    public var fitnessMachineServiceData: [UInt8]?
    public var rssi: Int

    public init(
        name: String? = nil,
        serviceUUIDs: [String] = [],
        manufacturerData: [UInt8]? = nil,
        fitnessMachineServiceData: [UInt8]? = nil,
        rssi: Int = -127
    ) {
        self.name = name
        self.serviceUUIDs = serviceUUIDs
        self.manufacturerData = manufacturerData
        self.fitnessMachineServiceData = fitnessMachineServiceData
        self.rssi = rssi
    }
}

/// FTMS advertising service data: a flags byte (bit 0, machine available), then
/// a `UInt16` machine-type mask (bit 0, treadmill).
public struct FitnessMachineServiceData: Sendable, Equatable {
    public var available: Bool
    public var treadmill: Bool

    public static func parse(_ bytes: [UInt8]) -> FitnessMachineServiceData? {
        guard bytes.count >= 3 else { return nil }
        let type = UInt16(bytes[1]) | UInt16(bytes[2]) << 8
        return FitnessMachineServiceData(available: bytes[0] & 0x01 != 0, treadmill: type & 0x0001 != 0)
    }
}

public enum PadDetector {
    /// ASCII marker the official HomeFitnessCode app filters on.
    public static let y5Marker = Array("SPAXV2WL".utf8)
    /// Company identifier in the captured Y5 manufacturer data.
    public static let y5CompanyIdentifier: UInt16 = 0x134B

    public static func advertisesFitnessMachine(_ ad: AdvertisementSummary) -> Bool {
        ad.serviceUUIDs.contains { matches($0, FTMSUUID.fitnessMachineService) }
    }

    public static func containsY5Marker(_ ad: AdvertisementSummary) -> Bool {
        guard let data = ad.manufacturerData, data.count >= y5Marker.count else { return false }
        for start in 0...(data.count - y5Marker.count) where data[start] == y5Marker[0] {
            if Array(data[start..<(start + y5Marker.count)]) == y5Marker { return true }
        }
        return false
    }

    /// Higher sorts first: an FTMS service, then the Y5 marker, then a treadmill
    /// hint in service data, then signal strength. The marker is a preference,
    /// never a requirement, so a different FTMS pad still connects.
    public static func rank(_ ad: AdvertisementSummary) -> Int {
        var score = 0
        if advertisesFitnessMachine(ad) { score += 1_000_000 }
        if containsY5Marker(ad) { score += 100_000 }
        if let data = ad.fitnessMachineServiceData.flatMap(FitnessMachineServiceData.parse), data.treadmill {
            score += 10_000
        }
        return score + max(-127, min(0, ad.rssi)) + 127
    }

    static func matches(_ uuid: String, _ short: String) -> Bool {
        let upper = uuid.uppercased()
        return upper == short.uppercased() || upper == FTMSUUID.expanded(short)
    }
}
