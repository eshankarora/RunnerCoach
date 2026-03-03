import Foundation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - RunCoordinate
// ─────────────────────────────────────────────────────────────────────────────

/// Codable GPS coordinate stored in RunRecord.
/// (CLLocationCoordinate2D is not Codable, so we use this wrapper.)
struct RunCoordinate: Codable {
    let latitude:  Double
    let longitude: Double
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - RunRecord
// ─────────────────────────────────────────────────────────────────────────────

/// Immutable record of a completed run session, persisted between launches.
struct RunRecord: Identifiable {
    let id:               UUID
    let date:             Date
    let goal:             RunGoal
    let durationSeconds:  TimeInterval
    let totalDistanceKm:  Double
    let avgPaceMinPerKm:  Double
    let avgHeartRate:     Double
    let maxHeartRate:     Double
    let cues:             [String]
    /// GPS breadcrumb trail saved at end of run. Empty for runs recorded
    /// before this field was added (backwards compatible via custom Codable).
    let routeCoordinates: [RunCoordinate]
}

// ── Custom Codable so older records without routeCoordinates still decode ─────

extension RunRecord: Codable {

    enum CodingKeys: String, CodingKey {
        case id, date, goal, durationSeconds, totalDistanceKm
        case avgPaceMinPerKm, avgHeartRate, maxHeartRate, cues, routeCoordinates
    }

    init(from decoder: Decoder) throws {
        let c             = try decoder.container(keyedBy: CodingKeys.self)
        id                = try c.decode(UUID.self,          forKey: .id)
        date              = try c.decode(Date.self,          forKey: .date)
        goal              = try c.decode(RunGoal.self,       forKey: .goal)
        durationSeconds   = try c.decode(TimeInterval.self,  forKey: .durationSeconds)
        totalDistanceKm   = try c.decode(Double.self,        forKey: .totalDistanceKm)
        avgPaceMinPerKm   = try c.decode(Double.self,        forKey: .avgPaceMinPerKm)
        avgHeartRate      = try c.decode(Double.self,        forKey: .avgHeartRate)
        maxHeartRate      = try c.decode(Double.self,        forKey: .maxHeartRate)
        cues              = try c.decode([String].self,      forKey: .cues)
        // Older records won't have this key — default to empty array.
        routeCoordinates  = (try? c.decode([RunCoordinate].self, forKey: .routeCoordinates)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id,               forKey: .id)
        try c.encode(date,             forKey: .date)
        try c.encode(goal,             forKey: .goal)
        try c.encode(durationSeconds,  forKey: .durationSeconds)
        try c.encode(totalDistanceKm,  forKey: .totalDistanceKm)
        try c.encode(avgPaceMinPerKm,  forKey: .avgPaceMinPerKm)
        try c.encode(avgHeartRate,     forKey: .avgHeartRate)
        try c.encode(maxHeartRate,     forKey: .maxHeartRate)
        try c.encode(cues,             forKey: .cues)
        try c.encode(routeCoordinates, forKey: .routeCoordinates)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - RunHistoryStore
// ─────────────────────────────────────────────────────────────────────────────

/// Persists the ordered list of completed run records to UserDefaults.
final class RunHistoryStore: ObservableObject {

    @Published private(set) var records: [RunRecord] = []   // newest first

    private let defaultsKey = "rc.runHistory"

    init() { load() }

    func add(_ record: RunRecord) {
        records.insert(record, at: 0)
        persist()
    }

    func delete(at offsets: IndexSet) {
        records.remove(atOffsets: offsets)
        persist()
    }

    private func load() {
        guard
            let data   = UserDefaults.standard.data(forKey: defaultsKey),
            let loaded = try? JSONDecoder().decode([RunRecord].self, from: data)
        else { return }
        records = loaded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}
