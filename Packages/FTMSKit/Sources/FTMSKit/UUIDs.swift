/// GATT identifiers, as strings `CBUUID(string:)` accepts.
///
/// FTMSKit does not import CoreBluetooth. The app turns these into `CBUUID`s.
public enum FTMSUUID {
    public static let fitnessMachineService = "1826"
    public static let fitnessMachineFeature = "2ACC"
    public static let treadmillData = "2ACD"
    public static let trainingStatus = "2AD3"
    public static let supportedSpeedRange = "2AD4"
    public static let supportedInclinationRange = "2AD5"
    public static let supportedResistanceLevelRange = "2AD6"
    public static let supportedHeartRateRange = "2AD7"
    public static let supportedPowerRange = "2AD8"
    public static let controlPoint = "2AD9"
    public static let machineStatus = "2ADA"

    public static let deviceInformationService = "180A"
    public static let manufacturerName = "2A29"
    public static let modelNumber = "2A24"
    public static let serialNumber = "2A25"
    public static let firmwareRevision = "2A26"
    public static let hardwareRevision = "2A27"
    public static let softwareRevision = "2A28"

    /// The characteristics the logging connection subscribes to.
    public static let notified = [treadmillData, machineStatus, trainingStatus]

    /// The characteristics read once after connect.
    public static let readOnce = [fitnessMachineFeature, supportedSpeedRange, supportedInclinationRange]

    public static let deviceInformation = [
        manufacturerName, modelNumber, serialNumber, firmwareRevision, hardwareRevision, softwareRevision,
    ]

    /// Expands a 16-bit UUID onto the Bluetooth base UUID.
    public static func expanded(_ short: String) -> String {
        "0000\(short.uppercased())-0000-1000-8000-00805F9B34FB"
    }
}
