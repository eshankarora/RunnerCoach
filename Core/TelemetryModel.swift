import Foundation
import Combine
import CoreLocation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Shared Types
// ─────────────────────────────────────────────────────────────────────────────

/// Direction a metric is heading over recent history.
enum Trend: String, Codable {
    case up, down, stable
}

/// The runner's session goal — sets the coaching context in every LLM prompt.
enum RunGoal: String, CaseIterable, Identifiable, Codable {
    case endurance  = "Endurance"
    case tempo      = "Tempo"
    case intervals  = "Intervals"
    case recovery   = "Recovery"
    case longRun    = "Long Run"
    var id: String { rawValue }
}

/// A point-in-time snapshot of the runner's current metrics and trends.
/// Passed to LLMClient (via Redactor) and FailSafeCoach.
struct TelemetrySnapshot {
    var heartRate: Double
    var pace: Double
    var averagePace: Double
    var cadence: Double?
    var distanceKm: Double
    var targetDistanceKm: Double
    var remainingDistanceKm: Double
    var elapsedSeconds: TimeInterval
    var timestamp: Date
    var hrTrend: Trend
    var paceTrend: Trend
    var cadenceTrend: Trend
    var hrDriftProxy: Double
    var goal: RunGoal
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Ring Buffer
// ─────────────────────────────────────────────────────────────────────────────

struct RingBuffer<T> {
    private var buffer: [T] = []
    private var writeIndex = 0
    private(set) var count = 0
    let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        buffer.reserveCapacity(capacity)
    }

    mutating func append(_ value: T) {
        if buffer.count < capacity {
            buffer.append(value)
        } else {
            buffer[writeIndex] = value
        }
        writeIndex = (writeIndex + 1) % capacity
        count = min(count + 1, capacity)
    }

    var elements: [T] {
        guard !buffer.isEmpty else { return [] }
        if buffer.count < capacity { return buffer }
        return Array(buffer[writeIndex...]) + Array(buffer[..<writeIndex])
    }

    var last: T?  { elements.last  }
    var first: T? { elements.first }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
        writeIndex = 0
        count = 0
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - TelemetryModel
// ─────────────────────────────────────────────────────────────────────────────

@MainActor
final class TelemetryModel: ObservableObject {

    // ── Live values ──────────────────────────────────────────────────────────
    @Published var currentHR: Double = 0
    @Published var currentPace: Double = 0
    @Published var currentCadence: Double? = nil
    @Published var totalDistanceKm: Double = 0
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var sessionActive = false
    @Published var isPaused      = false

    // ── Persisted user preferences ────────────────────────────────────────────
    /// Target race distance — persisted across app launches.
    @Published var targetDistanceKm: Double = 0
    /// Run goal for coaching context — persisted across app launches.
    @Published var goal: RunGoal = .endurance

    // ── History ring buffers ─────────────────────────────────────────────────
    private var hrHistory      = RingBuffer<Double>(capacity: 100)
    private var paceHistory    = RingBuffer<Double>(capacity: 100)
    private var cadenceHistory = RingBuffer<Double>(capacity: 100)

    // ── Session peak stats ────────────────────────────────────────────────────
    private(set) var peakHR: Double = 0

    // ── Pace smoothing ───────────────────────────────────────────────────────
    private var emaPace:             Double = 0
    private var lastPacePublishTime: Date   = .distantPast

    // ── Coaching cues ─────────────────────────────────────────────────────────
    /// Rolling window of the last 5 cues sent as LLM context each call.
    private(set) var recentCues: [String] = []
    private let maxRecentCues = 5
    /// Full log of every cue delivered this session — written to RunRecord.
    /// No cap: a 2-hour race at 60 s intervals produces ~120 cues.
    private(set) var sessionCues: [String] = []

    // ── Session timing ────────────────────────────────────────────────────────
    private(set) var sessionStartTime: Date? = nil
    /// Records the moment the session was paused so elapsed time excludes pauses.
    private var pausedAt: Date? = nil
    private var timer: AnyCancellable?

    // ── Persistence subscriptions ─────────────────────────────────────────────
    private var cancellables = Set<AnyCancellable>()
    private enum PersistKeys {
        static let targetDistance = "rc.targetDistance"
        static let runGoal        = "rc.runGoal"
    }

    /// GPS breadcrumb trail for the current session. Sampled every ~10 m.
    @Published var routeCoordinates: [CLLocationCoordinate2D] = []

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Init
    // ─────────────────────────────────────────────────────────────────────────

    init() {
        let ud      = UserDefaults.standard
        let dist    = ud.double(forKey: PersistKeys.targetDistance)
        let goalRaw = ud.string(forKey: PersistKeys.runGoal) ?? ""

        // Use the backing-store initializer to set values without triggering
        // didSet or objectWillChange during init.
        _targetDistanceKm = Published(initialValue: dist)
        _goal             = Published(initialValue: RunGoal(rawValue: goalRaw) ?? .endurance)

        // Persist future changes automatically.
        $targetDistanceKm
            .dropFirst()
            .sink { ud.set($0, forKey: PersistKeys.targetDistance) }
            .store(in: &cancellables)

        $goal
            .dropFirst()
            .sink { ud.set($0.rawValue, forKey: PersistKeys.runGoal) }
            .store(in: &cancellables)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Session Control
    // ─────────────────────────────────────────────────────────────────────────

    func startSession() {
        totalDistanceKm      = 0
        elapsedSeconds       = 0
        currentPace          = 0
        currentHR            = 0
        currentCadence       = nil
        peakHR               = 0
        emaPace              = 0
        lastPacePublishTime  = .distantPast
        hrHistory.reset()
        paceHistory.reset()
        cadenceHistory.reset()
        recentCues.removeAll()
        sessionCues.removeAll()
        routeCoordinates.removeAll()
        pausedAt             = nil

        sessionStartTime = Date()
        sessionActive    = true
        isPaused         = false
        startElapsedTimer()
    }

    func pauseSession() {
        timer?.cancel()
        pausedAt = Date()   // record when pause began
        isPaused = true
    }

    func resumeSession() {
        // Advance sessionStartTime forward by the paused duration so the elapsed
        // timer doesn't count time spent at water stations / traffic lights.
        if let start = sessionStartTime, let paused = pausedAt {
            let pausedDuration = Date().timeIntervalSince(paused)
            sessionStartTime   = start.addingTimeInterval(pausedDuration)
        }
        pausedAt = nil
        isPaused = false
        startElapsedTimer()
    }

    func endSession() {
        timer?.cancel()
        pausedAt         = nil
        sessionActive    = false
        isPaused         = false
        sessionStartTime = nil
        currentHR        = 0
        currentPace      = 0
        currentCadence   = nil
        totalDistanceKm  = 0
        elapsedSeconds   = 0
        emaPace          = 0
        lastPacePublishTime = .distantPast
        // targetDistanceKm and goal intentionally NOT reset — persist for next run.
    }

    private func startElapsedTimer() {
        timer = Timer.publish(every: 1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, let start = self.sessionStartTime else { return }
                self.elapsedSeconds = Date().timeIntervalSince(start)
            }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Data Ingestion
    // ─────────────────────────────────────────────────────────────────────────

    func updateHeartRate(_ hr: Double) {
        currentHR = hr
        hrHistory.append(hr)
        if hr > peakHR { peakHR = hr }
    }

    func appendRouteCoordinate(_ coord: CLLocationCoordinate2D) {
        guard sessionActive else { return }
        if let last = routeCoordinates.last {
            let lastLoc = CLLocation(latitude: last.latitude, longitude: last.longitude)
            let newLoc  = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
            guard newLoc.distance(from: lastLoc) >= 10 else { return }
        }
        routeCoordinates.append(coord)
    }

    func addDistance(_ deltaKm: Double) {
        guard sessionActive, deltaKm > 0 else { return }
        totalDistanceKm += deltaKm
    }

    func setDistanceFromBLE(_ km: Double) {
        guard sessionActive, km > 0 else { return }
        totalDistanceKm = km
    }

    func updatePaceFromLocation(_ minPerKm: Double) {
        guard minPerKm > 2, minPerKm < 20 else { return }
        updatePace(minPerKm)
    }

    func updatePaceFromPedometer(_ minPerKm: Double) {
        guard minPerKm > 2, minPerKm < 20 else { return }
        updatePace(minPerKm)
    }

    func updateCadence(_ spm: Double) {
        currentCadence = spm
        cadenceHistory.append(spm)
    }

    func appendCue(_ cue: String) {
        sessionCues.append(cue)                                    // full log
        recentCues.append(cue)                                     // LLM context window
        if recentCues.count > maxRecentCues { recentCues.removeFirst() }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Computed Properties
    // ─────────────────────────────────────────────────────────────────────────

    var averagePaceMinPerKm: Double {
        guard totalDistanceKm > 0.10, elapsedSeconds > 30 else { return 0 }
        return (elapsedSeconds / 60.0) / totalDistanceKm
    }

    var remainingDistanceKm: Double {
        guard targetDistanceKm > 0 else { return 0 }
        return max(0, targetDistanceKm - totalDistanceKm)
    }

    var avgHeartRate: Double {
        let elems = hrHistory.elements
        guard !elems.isEmpty else { return 0 }
        return elems.reduce(0, +) / Double(elems.count)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Run Record Builder
    // ─────────────────────────────────────────────────────────────────────────

    /// Captures current session stats. Call BEFORE endSession() to preserve data.
    func buildRunRecord() -> RunRecord {
        RunRecord(
            id:               UUID(),
            date:             sessionStartTime ?? Date(),
            goal:             goal,
            durationSeconds:  elapsedSeconds,
            totalDistanceKm:  totalDistanceKm,
            avgPaceMinPerKm:  averagePaceMinPerKm,
            avgHeartRate:     avgHeartRate,
            maxHeartRate:     peakHR,
            cues:             sessionCues,
            routeCoordinates: routeCoordinates.map {
                RunCoordinate(latitude: $0.latitude, longitude: $0.longitude)
            }
        )
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Trend Computation
    // ─────────────────────────────────────────────────────────────────────────

    private func trend(from buffer: RingBuffer<Double>, threshold: Double = 0.015) -> Trend {
        let samples = buffer.elements
        guard samples.count >= 4 else { return .stable }
        let third    = max(samples.count / 3, 1)
        let earlyAvg = samples.prefix(third).reduce(0, +) / Double(third)
        let lateAvg  = samples.suffix(third).reduce(0, +) / Double(third)
        let delta    = (lateAvg - earlyAvg) / max(abs(earlyAvg), 1)
        if delta >  threshold { return .up   }
        if delta < -threshold { return .down }
        return .stable
    }

    var hrDriftProxy: Double {
        let hrElems   = hrHistory.elements
        let paceElems = paceHistory.elements
        guard hrElems.count >= 4, paceElems.count >= 4 else { return 0 }
        let n          = 4
        let recentHR   = hrElems.suffix(n).reduce(0, +)   / Double(n)
        let earlyHR    = hrElems.prefix(n).reduce(0, +)   / Double(n)
        let recentPace = paceElems.suffix(n).reduce(0, +) / Double(n)
        let earlyPace  = paceElems.prefix(n).reduce(0, +) / Double(n)
        return (recentHR - earlyHR) + (recentPace - earlyPace) * 10
    }

    func snapshot() -> TelemetrySnapshot {
        TelemetrySnapshot(
            heartRate:           currentHR,
            pace:                currentPace,
            averagePace:         averagePaceMinPerKm,
            cadence:             currentCadence,
            distanceKm:          totalDistanceKm,
            targetDistanceKm:    targetDistanceKm,
            remainingDistanceKm: remainingDistanceKm,
            elapsedSeconds:      elapsedSeconds,
            timestamp:           Date(),
            hrTrend:             trend(from: hrHistory),
            paceTrend:           trend(from: paceHistory),
            cadenceTrend:        currentCadence != nil ? trend(from: cadenceHistory) : .stable,
            hrDriftProxy:        hrDriftProxy,
            goal:                goal
        )
    }

    private func updatePace(_ minPerKm: Double) {
        let alpha = 0.20
        emaPace = emaPace > 0
            ? alpha * minPerKm + (1.0 - alpha) * emaPace
            : minPerKm
        paceHistory.append(emaPace)
        let now = Date()
        if now.timeIntervalSince(lastPacePublishTime) >= 10 {
            currentPace         = emaPace
            lastPacePublishTime = now
        }
    }
}
