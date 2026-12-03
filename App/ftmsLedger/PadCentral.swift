@preconcurrency import CoreBluetooth
import Foundation
import FTMSKit
import os

/// The CoreBluetooth implementation of `PadTransport`.
///
/// The central is created with a `nil` queue, so every delegate callback
/// arrives on the main thread; the class is `@MainActor` and the delegate
/// conformances are `@preconcurrency`. Only `[UInt8]` values leave this type.
///
/// The logging connection reads and subscribes. The Fitness Machine Control
/// Point (`0x2AD9`) is written only through `writeControlPoint`, with bytes from
/// `BeltController`, after the owner turned control on and indications are enabled.
///
/// The central opts into state restoration, so iOS can relaunch the app and
/// hand back the connection while the phone is locked. That is best effort.
@MainActor
final class PadCentral: NSObject, PadTransport {
    var onEvent: ((PadEvent) -> Void)?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var seen: [UUID: CBPeripheral] = [:]
    private var advertisements: [UUID: DiscoveredPad] = [:]
    private var characteristics: [String: CBCharacteristic] = [:]
    private var rangeRetries: Set<String> = []
    private var wantsScan: Bool?
    private var target: (id: UUID, name: String)?
    private var userDisconnected = false
    private var batchTask: Task<Void, Never>?
    private var wantsControl = false
    private static let restoreIdentifier = "it.andrealin.ftmsledger.central"
    private let log = Logger(subsystem: "it.andrealin.ftmsledger", category: "ble")

    private static let fitnessMachine = CBUUID(string: FTMSUUID.fitnessMachineService)
    private static let deviceInformation = CBUUID(string: FTMSUUID.deviceInformationService)

    func activate() {
        guard central == nil else { return }
        central = CBCentralManager(
            delegate: self,
            queue: nil,
            options: [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier]
        )
    }

    func setControlIndications(_ enabled: Bool) {
        wantsControl = enabled
        guard let peripheral, let characteristic = characteristics[FTMSUUID.controlPoint] else { return }
        peripheral.setNotifyValue(enabled, for: characteristic)
    }

    func writeControlPoint(_ bytes: [UInt8]) {
        guard wantsControl, let peripheral, let characteristic = characteristics[FTMSUUID.controlPoint] else {
            onEvent?(.controlWriteFailed("The pad has no control point on this connection."))
            return
        }
        peripheral.writeValue(Data(bytes), for: characteristic, type: .withResponse)
    }

    func startScan(showAll: Bool) {
        activate()
        wantsScan = showAll
        guard let central, central.state == .poweredOn else { return }
        central.stopScan()
        advertisements.removeAll()
        // The first pass filters on 0x1826. "Show other devices" drops the filter so
        // a pad that only advertises a name can still be chosen.
        central.scanForPeripherals(
            withServices: showAll ? nil : [Self.fitnessMachine],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        onEvent?(.state(.scanning))
        startBatching()
    }

    func stopScan() {
        wantsScan = nil
        batchTask?.cancel()
        batchTask = nil
        central?.stopScan()
    }

    func connect(_ id: UUID) {
        activate()
        stopScan()
        guard let central else { return }
        let candidate = seen[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first
        guard let candidate else { return }
        target = (id, candidate.name ?? advertisements[id]?.name ?? "Walking pad")
        open(candidate)
    }

    func reconnect(id: UUID, name: String) {
        target = (id, name)
        activate()
        guard let central, central.state == .poweredOn else { return }
        if let known = central.retrievePeripherals(withIdentifiers: [id]).first {
            open(known)
        } else {
            central.scanForPeripherals(withServices: nil, options: nil)
            onEvent?(.state(.reconnecting))
        }
    }

    func disconnect() {
        userDisconnected = true
        target = nil
        if let peripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        onEvent?(.state(.idle))
    }

    private func open(_ candidate: CBPeripheral) {
        userDisconnected = false
        peripheral = candidate
        candidate.delegate = self
        characteristics.removeAll()
        rangeRetries.removeAll()
        onEvent?(.state(.connecting))
        central?.connect(candidate, options: nil)
    }

    private func startBatching() {
        batchTask?.cancel()
        batchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                let sorted = self.advertisements.values.sorted { $0.rank > $1.rank }
                self.onEvent?(.discovered(sorted))
            }
        }
    }

    private func read(_ uuid: String) {
        guard let peripheral, let characteristic = characteristics[uuid] else { return }
        peripheral.readValue(for: characteristic)
    }
}

extension PadCentral: @preconcurrency CBCentralManagerDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        // iOS relaunched the app for a connection it kept. Reattach; the
        // unfinished walk recovery and the engine take it from there.
        guard let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first else { return }
        peripheral = restored
        restored.delegate = self
        target = (restored.identifier, restored.name ?? "Walking pad")
        if restored.state == .connected {
            restored.discoverServices(nil)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if let wantsScan {
                startScan(showAll: wantsScan)
            } else if let target {
                reconnect(id: target.id, name: target.name)
            } else {
                onEvent?(.state(.idle))
            }
        case .poweredOff:
            onEvent?(.state(.poweredOff))
        case .unauthorized:
            onEvent?(.state(.unauthorized))
        case .unsupported:
            onEvent?(.state(.unsupported))
        default:
            break
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let summary = AdvertisementSummary(
            name: name,
            serviceUUIDs: services.map(\.uuidString),
            manufacturerData: manufacturer.map { [UInt8]($0) },
            fitnessMachineServiceData: serviceData?[Self.fitnessMachine].map { [UInt8]($0) },
            rssi: RSSI.intValue
        )
        seen[peripheral.identifier] = peripheral
        advertisements[peripheral.identifier] = DiscoveredPad(
            id: peripheral.identifier,
            name: name ?? (PadDetector.containsY5Marker(summary) ? "HomeFitnessCode Y5" : "Unnamed device"),
            advertisement: summary
        )
        if let target, wantsScan == nil, peripheral.identifier == target.id || name == target.name {
            central.stopScan()
            open(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        // iOS negotiates the ATT MTU itself. The Y5's 18-byte record fits the
        // default; a fuller record arrives split, and FTMSKit reassembles it.
        log.debug("connected, write length \(peripheral.maximumWriteValueLength(for: .withoutResponse))")
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        onEvent?(.state(.reconnecting))
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let unexpected = !userDisconnected
        onEvent?(.disconnected(atMs: MonotonicClock.nowMs(), unexpected: unexpected))
        characteristics.removeAll()
        if unexpected, target != nil {
            // A pending connect does not time out: iOS reconnects when the pad is back.
            onEvent?(.state(.reconnecting))
            central.connect(peripheral, options: nil)
        } else {
            self.peripheral = nil
            onEvent?(.state(.idle))
        }
    }
}

extension PadCentral: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        guard services.contains(where: { $0.uuid == Self.fitnessMachine }) else {
            // Not an MVP pad. Record what it did expose, and stop.
            onEvent?(.rejected(serviceUUIDs: services.map(\.uuid.uuidString)))
            userDisconnected = true
            target = nil
            central?.cancelPeripheralConnection(peripheral)
            return
        }
        for service in services where service.uuid == Self.fitnessMachine || service.uuid == Self.deviceInformation {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            characteristics[characteristic.uuid.uuidString] = characteristic
        }
        if service.uuid == Self.deviceInformation {
            FTMSUUID.deviceInformation.forEach(read)
            return
        }
        guard service.uuid == Self.fitnessMachine else { return }
        onEvent?(.connected(id: peripheral.identifier, name: target?.name ?? peripheral.name ?? "Walking pad"))
        onEvent?(.state(.connected))
        // Feature, then the ranges that exist, then notifications.
        FTMSUUID.readOnce.forEach(read)
        read(FTMSUUID.trainingStatus)
        for uuid in FTMSUUID.notified {
            if let characteristic = characteristics[uuid] {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        if wantsControl, let controlPoint = characteristics[FTMSUUID.controlPoint] {
            peripheral.setNotifyValue(true, for: controlPoint)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid.uuidString == FTMSUUID.controlPoint else { return }
        onEvent?(.controlIndications(enabled: error == nil && characteristic.isNotifying))
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid.uuidString == FTMSUUID.controlPoint, let error else { return }
        // The write response is not success; only the indication is. A failed
        // write (for example ATT 0xFE, a procedure already in progress) is surfaced.
        onEvent?(.controlWriteFailed(error.localizedDescription))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid.uuidString
        let now = MonotonicClock.nowMs()
        guard error == nil, let value = characteristic.value else {
            if uuid == FTMSUUID.supportedSpeedRange || uuid == FTMSUUID.supportedInclinationRange {
                if rangeRetries.insert(uuid).inserted {
                    read(uuid)
                } else {
                    onEvent?(.rangeReadFailed(characteristic: uuid))
                }
            }
            return
        }
        let bytes = [UInt8](value)
        #if DEBUG
        log.debug("\(uuid, privacy: .public) \(Hex.string(bytes), privacy: .public)")
        #endif
        switch uuid {
        case FTMSUUID.treadmillData: onEvent?(.treadmillData(bytes, atMs: now))
        case FTMSUUID.machineStatus: onEvent?(.machineStatus(bytes, atMs: now))
        case FTMSUUID.trainingStatus: onEvent?(.trainingStatus(bytes, atMs: now))
        case FTMSUUID.fitnessMachineFeature: onEvent?(.feature(bytes))
        case FTMSUUID.supportedSpeedRange: onEvent?(.speedRange(bytes))
        case FTMSUUID.supportedInclinationRange: onEvent?(.inclinationRange(bytes))
        case FTMSUUID.controlPoint: onEvent?(.controlPointIndication(bytes, atMs: now))
        case let info where FTMSUUID.deviceInformation.contains(info):
            onEvent?(.deviceInformation(characteristic: info, value: String(decoding: bytes, as: UTF8.self)))
        default:
            break
        }
    }
}
