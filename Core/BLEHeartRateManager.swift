import CoreBluetooth
import Foundation

/// Connects to a Garmin Forerunner 265 (or any BLE fitness device) and streams
/// live HR, pace, and cadence into TelemetryModel.
///
/// Data flow: Garmin Watch (BLE broadcast) → CoreBluetooth → TelemetryModel
/// Latency: ~1 second (real-time, no Apple Health middleman)
///
/// Two standard BLE services are read:
///   • Heart Rate Service      (0x180D) → heart rate (bpm)
///   • Running Speed & Cadence (0x1814) → pace (min/km) + cadence (steps/min)
///
/// To enable on Forerunner 265 — use "Virtual Run" activity:
///   On the watch, start a "Virtual Run" activity. This broadcasts HR + pace + cadence.
///   Alternatively for HR-only: Hold UP → Health & Wellness → Wrist HR → Broadcast HR.
@MainActor
final class BLEHeartRateManager: NSObject, ObservableObject {

    // ── Bluetooth SIG standard service UUIDs ─────────────────────────────────
    private static let heartRateServiceUUID     = CBUUID(string: "180D")
    private static let rscServiceUUID           = CBUUID(string: "1814")   // Running Speed & Cadence

    // ── Characteristic UUIDs ──────────────────────────────────────────────────
    private static let heartRateMeasurementUUID = CBUUID(string: "2A37")
    private static let rscMeasurementUUID       = CBUUID(string: "2A53")   // RSC Measurement

    // ── Published state ───────────────────────────────────────────────────────
    @Published var connectionState: BLEConnectionState = .disconnected
    @Published var lastError: String?

    // Which metrics are live (shown in UI)
    @Published var hasHeartRate = false
    @Published var hasPaceAndCadence = false

    // ── Private ───────────────────────────────────────────────────────────────
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private let telemetry: TelemetryModel

    // EMA smoothing — same α as HealthKitManager for consistency
    private let emaAlpha: Double = 0.3
    private var smoothedHR: Double?

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Init
    // ─────────────────────────────────────────────────────────────────────────

    init(telemetryModel: TelemetryModel) {
        self.telemetry = telemetryModel
        super.init()
        central = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "RunnerCoachBLE"]
        )
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Public API
    // ─────────────────────────────────────────────────────────────────────────

    /// Scans for any peripheral advertising HR or RSC service.
    /// Called automatically when Bluetooth powers on.
    func startScanning() {
        guard central.state == .poweredOn else { return }
        guard !central.isScanning else { return }
        connectionState = .scanning
        // Scan for either service — Garmin's Virtual Run broadcasts both
        central.scanForPeripherals(
            withServices: [Self.heartRateServiceUUID, Self.rscServiceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    func stopScanning() {
        central.stopScan()
    }

    func disconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Connection State
// ─────────────────────────────────────────────────────────────────────────────

enum BLEConnectionState: Equatable {
    case disconnected
    case scanning
    case connecting
    case connected(deviceName: String)
    case unavailable        // Bluetooth off or not authorized

    var displayText: String {
        switch self {
        case .disconnected:          return "Not connected"
        case .scanning:              return "Scanning…"
        case .connecting:            return "Connecting…"
        case .connected(let name):   return name
        case .unavailable:           return "Bluetooth unavailable"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }

    var symbolName: String {
        switch self {
        case .connected:             return "antenna.radiowaves.left.and.right"
        case .scanning, .connecting: return "antenna.radiowaves.left.and.right"
        case .disconnected,
             .unavailable:           return "antenna.radiowaves.left.and.right.slash"
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - CBCentralManagerDelegate
// ─────────────────────────────────────────────────────────────────────────────

extension BLEHeartRateManager: CBCentralManagerDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            switch central.state {
            case .poweredOn:
                self.startScanning()
            case .poweredOff:
                self.connectionState = .unavailable
                self.lastError = "Bluetooth is off. Enable it in Settings to connect your watch."
            case .unauthorized:
                self.connectionState = .unavailable
                self.lastError = "Bluetooth permission denied. Allow access in Settings → Privacy → Bluetooth."
            case .resetting, .unknown, .unsupported:
                self.connectionState = .unavailable
            @unknown default:
                break
            }
        }
    }

    // State restoration — reconnect to a previously paired peripheral after app relaunch
    nonisolated func centralManager(_ central: CBCentralManager,
                                    willRestoreState dict: [String: Any]) {
        Task { @MainActor in
            if let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey]
                as? [CBPeripheral], let p = peripherals.first {
                self.peripheral = p
                p.delegate = self
                self.central.connect(p, options: nil)
                self.connectionState = .connecting
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any],
                                    rssi RSSI: NSNumber) {
        Task { @MainActor in
            self.central.stopScan()
            self.peripheral = peripheral
            self.connectionState = .connecting
            self.central.connect(peripheral, options: nil)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            peripheral.delegate = self
            self.connectionState = .connected(deviceName: peripheral.name ?? "Garmin Watch")
            self.lastError = nil
            // Discover both HR and RSC services in one call
            peripheral.discoverServices([Self.heartRateServiceUUID, Self.rscServiceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.peripheral = nil
            self.smoothedHR = nil
            self.hasHeartRate = false
            self.hasPaceAndCadence = false
            self.connectionState = .disconnected
            self.startScanning()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        Task { @MainActor in
            self.peripheral = nil
            self.connectionState = .disconnected
            self.lastError = error?.localizedDescription
            self.startScanning()
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - CBPeripheralDelegate
// ─────────────────────────────────────────────────────────────────────────────

extension BLEHeartRateManager: CBPeripheralDelegate {

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services {
            switch service.uuid {
            case Self.heartRateServiceUUID:
                peripheral.discoverCharacteristics([Self.heartRateMeasurementUUID], for: service)
            case Self.rscServiceUUID:
                peripheral.discoverCharacteristics([Self.rscMeasurementUUID], for: service)
            default:
                break
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        guard let chars = service.characteristics else { return }
        for char in chars {
            // Subscribe to whichever characteristic we care about
            if char.uuid == Self.heartRateMeasurementUUID ||
               char.uuid == Self.rscMeasurementUUID {
                peripheral.setNotifyValue(true, for: char)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        guard let data = characteristic.value else { return }

        switch characteristic.uuid {
        case Self.heartRateMeasurementUUID:
            handleHR(data: data)
        case Self.rscMeasurementUUID:
            handleRSC(data: data)
        default:
            break
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Heart Rate Parsing
    // ─────────────────────────────────────────────────────────────────────────
    //
    // BLE HR Measurement format (Bluetooth SIG 0x2A37):
    //   Byte 0  = Flags
    //             bit 0 → 0 = HR is UInt8 (byte 1)
    //                     1 = HR is UInt16 (bytes 1-2, little-endian)
    //   Byte 1  = HR value or low byte of UInt16
    //   Byte 2  = High byte of UInt16 (only if bit 0 set)

    private nonisolated func handleHR(data: Data) {
        guard data.count >= 2 else { return }
        let flags    = data[0]
        let isUInt16 = (flags & 0x01) != 0
        let rawHR: Double
        if isUInt16 {
            guard data.count >= 3 else { return }
            rawHR = Double(UInt16(data[1]) | (UInt16(data[2]) << 8))
        } else {
            rawHR = Double(data[1])
        }
        guard rawHR > 20 else { return }

        Task { @MainActor in
            let smoothed: Double
            if let prev = self.smoothedHR {
                smoothed = self.emaAlpha * rawHR + (1 - self.emaAlpha) * prev
            } else {
                smoothed = rawHR
            }
            self.smoothedHR = smoothed
            self.hasHeartRate = true
            self.telemetry.updateHeartRate(smoothed)
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Running Speed & Cadence Parsing
    // ─────────────────────────────────────────────────────────────────────────
    //
    // BLE RSC Measurement format (Bluetooth SIG 0x2A53):
    //   Byte 0        = Flags
    //                   bit 0 → Instantaneous Stride Length present
    //                   bit 1 → Total Distance present
    //                   bit 2 → Walking (0) or Running (1)
    //   Bytes 1-2     = Instantaneous Speed (uint16 LE, units: 1/256 m/s)
    //   Byte 3        = Instantaneous Cadence (uint8, strides/min)
    //                   multiply × 2 to get steps/min (two steps per stride)
    //   Bytes 4-5     = Stride Length (uint16 LE, 0.01 m) — if bit 0 set
    //   Bytes 4-7 or
    //         6-9     = Total Distance (uint32 LE, 0.1 m) — if bit 1 set

    private nonisolated func handleRSC(data: Data) {
        guard data.count >= 4 else { return }

        let flags = data[0]

        // Speed: uint16 little-endian, unit = 1/256 m/s
        let rawSpeed = UInt16(data[1]) | (UInt16(data[2]) << 8)
        let speedMPS = Double(rawSpeed) / 256.0          // metres per second

        // Cadence: strides/min → steps/min (×2)
        let stridesPerMin = Double(data[3])
        let stepsPerMin   = stridesPerMin * 2.0

        // Convert speed to pace (min/km); guard against zero
        guard speedMPS > 0.3 else { return }             // < 0.3 m/s ≈ barely moving
        let paceMinPerKm = (1000.0 / speedMPS) / 60.0

        // Parse total distance if present (bit 1)
        var totalDistanceKm: Double? = nil
        let hasStride   = (flags & 0x01) != 0
        let hasDist     = (flags & 0x02) != 0
        if hasDist {
            let distOffset = 4 + (hasStride ? 2 : 0)
            if data.count >= distOffset + 4 {
                let rawDist = UInt32(data[distOffset])
                           | (UInt32(data[distOffset + 1]) << 8)
                           | (UInt32(data[distOffset + 2]) << 16)
                           | (UInt32(data[distOffset + 3]) << 24)
                totalDistanceKm = Double(rawDist) / 10_000.0  // 0.1 m → km
            }
        }

        Task { @MainActor in
            self.hasPaceAndCadence = true
            self.telemetry.updatePaceFromLocation(paceMinPerKm)     // reuses existing pace path
            if stepsPerMin > 0 {
                self.telemetry.updateCadence(stepsPerMin)
            }
            // If watch provides total distance, use it directly (more accurate than GPS)
            if let dist = totalDistanceKm {
                self.telemetry.setDistanceFromBLE(dist)
            }
        }
    }
}
