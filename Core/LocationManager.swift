import CoreLocation
import CoreMotion
import Foundation

/// Manages CoreLocation + CoreMotion for live run tracking.
///
/// Distance source  → CMPedometer (accelerometer-based; works indoors & outdoors)
/// Pace source      → GPS speed (Doppler-based; accurate outdoors)
/// Cadence source   → CMPedometer (steps/min; available whenever motion permission granted)
///
/// Keeping location active also keeps the app process alive in the background
/// (alongside Background Audio mode used by the speech synthesizer).
@MainActor
final class LocationManager: NSObject, ObservableObject {

    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published var lastError: String?

    private let manager   = CLLocationManager()
    private let pedometer = CMPedometer()
    private let telemetry: TelemetryModel

    /// Cumulative distance (km) reported by pedometer since session start.
    /// Used to compute deltas for each pedometer callback.
    private var lastPedometerDistanceKm: Double = 0

    init(telemetryModel: TelemetryModel) {
        self.telemetry = telemetryModel
        super.init()

        manager.delegate = self
        // Best accuracy for Doppler-speed pace readings; pedometer handles distance.
        manager.desiredAccuracy             = kCLLocationAccuracyBest
        manager.distanceFilter              = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = false
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Public
    // ─────────────────────────────────────────────────────────────────────────

    func requestAuthorization() {
        manager.requestWhenInUseAuthorization()
    }

    func startUpdates() {
        guard authorizationStatus == .authorizedWhenInUse ||
              authorizationStatus == .authorizedAlways else { return }

        // Reset pedometer baseline for this session.
        lastPedometerDistanceKm = 0

        // ── GPS: pace only ────────────────────────────────────────────────
        manager.startUpdatingLocation()

        // ── Pedometer: distance + cadence (works indoors & outdoors) ─────
        guard CMPedometer.isDistanceAvailable() else { return }
        pedometer.startUpdates(from: Date()) { [weak self] data, error in
            guard let self, let data, error == nil else { return }
            Task { @MainActor [weak self] in
                self?.handlePedometerData(data)
            }
        }
    }

    func stopUpdates() {
        manager.stopUpdatingLocation()
        pedometer.stopUpdates()
        lastPedometerDistanceKm = 0
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Private
    // ─────────────────────────────────────────────────────────────────────────

    private func handlePedometerData(_ data: CMPedometerData) {
        // ── Distance ──────────────────────────────────────────────────────
        // CMPedometer gives cumulative distance (m) from the start time.
        if let distanceM = data.distance?.doubleValue, distanceM > 0 {
            let distanceKm = distanceM / 1000.0
            let delta = distanceKm - lastPedometerDistanceKm
            if delta > 0 {
                telemetry.addDistance(delta)
                lastPedometerDistanceKm = distanceKm
            }
        }

        // ── Cadence ───────────────────────────────────────────────────────
        // currentCadence is steps/second → multiply by 60 for steps/min.
        if let cadenceSPS = data.currentCadence?.doubleValue {
            let cadenceSPM = cadenceSPS * 60.0
            telemetry.updateCadence(cadenceSPM)
        }

        // ── Pace ──────────────────────────────────────────────────────────
        // currentPace is sec/meter → convert to min/km. Provides pace even
        // when GPS signal is poor (indoors, dense city, under bridges).
        if let paceSecPerM = data.currentPace?.doubleValue, paceSecPerM > 0 {
            let paceMinPerKm = paceSecPerM * 1000.0 / 60.0
            telemetry.updatePaceFromPedometer(paceMinPerKm)
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - CLLocationManagerDelegate
// ─────────────────────────────────────────────────────────────────────────────

extension LocationManager: CLLocationManagerDelegate {

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didUpdateLocations locations: [CLLocation]
    ) {
        guard let loc = locations.last else { return }

        Task { @MainActor in
            // Pace from GPS Doppler speed (accurate even without great positional fix).
            if loc.speed > 0.5, loc.speedAccuracy > 0, loc.speedAccuracy < 3 {
                let paceMinPerKm = (1000.0 / loc.speed) / 60.0
                self.telemetry.updatePaceFromLocation(paceMinPerKm)
            }
            // Route breadcrumb — only accurate GPS fixes (< 20 m horizontal error).
            if loc.horizontalAccuracy > 0, loc.horizontalAccuracy < 20 {
                self.telemetry.appendRouteCoordinate(loc.coordinate)
            }
            // Note: distance is now handled exclusively by CMPedometer above.
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.authorizationStatus = manager.authorizationStatus
            if manager.authorizationStatus == .authorizedWhenInUse ||
               manager.authorizationStatus == .authorizedAlways {
                manager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManager(
        _ manager: CLLocationManager,
        didFailWithError error: Error
    ) {
        Task { @MainActor in
            if let cle = error as? CLError, cle.code == .locationUnknown { return }
            self.lastError = error.localizedDescription
        }
    }
}
