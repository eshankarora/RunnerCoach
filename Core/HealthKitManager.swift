import HealthKit
import Combine

/// Requests HealthKit permissions and streams live running metrics.
///
/// Data flow: Garmin Watch → Garmin Connect iOS → Apple Health → HKAnchoredObjectQuery → TelemetryModel
/// Typical latency from Garmin to Apple Health: 5–20 seconds.
@MainActor
final class HealthKitManager: ObservableObject {

    @Published var isAuthorized = false
    @Published var lastError: String?

    private let store        = HKHealthStore()
    private let telemetry:    TelemetryModel

    // HealthKit anchors persist across query re-executions to avoid re-processing old samples.
    private var hrAnchor:       HKQueryAnchor?
    private var distAnchor:     HKQueryAnchor?
    private var hrQuery:        HKAnchoredObjectQuery?
    private var distQuery:      HKAnchoredObjectQuery?

    // EMA (Exponential Moving Average) smoothing: α=0.3 means ~30% new, ~70% history.
    private let emaAlpha: Double = 0.3
    private var smoothedHR: Double?

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: HealthKit Types to Read
    // ─────────────────────────────────────────────────────────────────────────

    private var readTypes: Set<HKObjectType> {
        var types = Set<HKObjectType>()
        let ids: [HKQuantityTypeIdentifier] = [
            .heartRate,
            .distanceWalkingRunning,
            .activeEnergyBurned,
            .runningStrideLength,
            .stepCount,
            .vo2Max,
            .restingHeartRate,   // needed for RunnerProfileBuilder
        ]
        for id in ids {
            if let t = HKObjectType.quantityType(forIdentifier: id) { types.insert(t) }
        }
        types.insert(HKObjectType.workoutType())   // past running workouts for RunnerProfileBuilder
        return types
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Init
    // ─────────────────────────────────────────────────────────────────────────

    init(telemetryModel: TelemetryModel) {
        self.telemetry = telemetryModel
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Public API
    // ─────────────────────────────────────────────────────────────────────────

    /// Call once from the permission screen (or onAppear). Safe to call repeatedly.
    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            lastError = "HealthKit is not available on this device (simulator or iPad)."
            return
        }
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
            isAuthorized = true
            startLiveQueries()
        } catch {
            lastError = "HealthKit authorization failed: \(error.localizedDescription)"
        }
    }

    func startLiveQueries() {
        startHeartRateQuery()
        startDistanceQuery()
    }

    func stopLiveQueries() {
        if let q = hrQuery   { store.stop(q) }
        if let q = distQuery { store.stop(q) }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Heart Rate Query
    // ─────────────────────────────────────────────────────────────────────────

    private func startHeartRateQuery() {
        guard let hrType = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }

        // Shared handler for both initial load and live updates
        let handler: HKAnchoredObjectQueryHandler = { [weak self] _, samples, _, newAnchor, error in
            guard let self else { return }

            Task { @MainActor in
                if let error { self.lastError = error.localizedDescription; return }
                self.hrAnchor = newAnchor
                self.processHR(samples: samples)
            }
        }

        let query = HKAnchoredObjectQuery(
            type:           hrType,
            predicate:      recentPredicate(),
            anchor:         hrAnchor,
            limit:          HKObjectQueryNoLimit,
            resultsHandler: handler
        )
        query.updateHandler = handler

        hrQuery = query
        store.execute(query)
    }

    private func processHR(samples: [HKSample]?) {
        guard let qs = samples as? [HKQuantitySample], let latest = qs.last else { return }

        let raw = latest.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))

        // EMA smoothing
        let smoothed: Double
        if let prev = smoothedHR {
            smoothed = emaAlpha * raw + (1 - emaAlpha) * prev
        } else {
            smoothed = raw
        }
        smoothedHR = smoothed

        telemetry.updateHeartRate(smoothed)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Distance Query
    // ─────────────────────────────────────────────────────────────────────────

    private func startDistanceQuery() {
        guard let distType = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning) else { return }

        var initialLoadDone = false

        let handler: HKAnchoredObjectQueryHandler = { [weak self] _, samples, _, newAnchor, error in
            guard let self else { return }

            Task { @MainActor in
                if let error { self.lastError = error.localizedDescription; return }
                self.distAnchor = newAnchor

                // Skip the initial bulk load (historical data before session start).
                // The updateHandler delivers only new deltas after the session begins.
                if !initialLoadDone {
                    initialLoadDone = true
                    return
                }

                self.processDist(samples: samples)
            }
        }

        let query = HKAnchoredObjectQuery(
            type:           distType,
            predicate:      recentPredicate(),
            anchor:         distAnchor,
            limit:          HKObjectQueryNoLimit,
            resultsHandler: handler
        )
        query.updateHandler = handler

        distQuery = query
        store.execute(query)
    }

    private func processDist(samples: [HKSample]?) {
        guard let qs = samples as? [HKQuantitySample] else { return }
        let deltaKm = qs.reduce(0.0) { $0 + $1.quantity.doubleValue(for: .meter()) } / 1000.0
        telemetry.addDistance(deltaKm)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Helpers
    // ─────────────────────────────────────────────────────────────────────────

    /// Only fetch samples from the last 12 hours (covers any single run).
    private func recentPredicate() -> NSPredicate {
        let start = Date().addingTimeInterval(-12 * 3600)
        return HKQuery.predicateForSamples(withStart: start, end: nil, options: .strictStartDate)
    }
}

// Convenient typealias for the HealthKit anchored query handler closure.
private typealias HKAnchoredObjectQueryHandler =
    (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void
