import Foundation
import HealthKit

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - RunnerProfile
// ─────────────────────────────────────────────────────────────────────────────

/// HealthKit-derived fitness stats. Computed once per launch, cached in CoachingLoop.
/// Codable so it can be persisted to UserDefaults and restored instantly on next launch.
struct RunnerProfile: Codable {

    // ── Physiological baseline ────────────────────────────────────────────────
    var restingHR:  Double = 0   // bpm (30-day avg); 0 = not available
    var maxHR:      Double = 0   // peak HR seen in workouts (last 90d); 0 = not available
    var vo2Max:     Double = 0   // ml/kg/min; 0 = not available

    // ── Training load ─────────────────────────────────────────────────────────
    var weeklyAvgKm:    Double = 0   // avg km/week over last 4 weeks
    var longestRunKm:   Double = 0   // longest single run in last 90 days
    var recentRunCount: Int    = 0   // total runs in last 90 days

    // ── Pace ranges (from workout history) ───────────────────────────────────
    var typicalEasyPaceMinPerKm: Double = 0   // median of slower half of runs
    var typicalHardPaceMinPerKm: Double = 0   // median of faster half of runs

    var isAvailable: Bool { recentRunCount > 0 || restingHR > 0 || vo2Max > 0 }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: LLM System Prompt Context
    // ─────────────────────────────────────────────────────────────────────────

    /// Compact, one-paragraph string injected at the end of the LLM system prompt.
    /// Returns empty string if no data is available.
    func systemPromptContext(user: UserProfile) -> String {
        guard isAvailable || user.hasData else { return "" }

        var lines: [String] = []

        // ── Identity ──────────────────────────────────────────────────────────
        var id = user.name.isEmpty ? "This runner" : user.name
        var details: [String] = []
        if user.age > 0                   { details.append("\(user.age)yo") }
        if user.gender != .preferNotToSay { details.append(user.gender.rawValue.lowercased()) }
        if user.weightKg > 0             { details.append(String(format: "%.0fkg", user.weightKg)) }
        details.append(user.fitnessLevel.rawValue.lowercased() + " runner")
        id += " (\(details.joined(separator: ", ")))"
        lines.append(id)

        // ── Physiological baseline ────────────────────────────────────────────
        var physio: [String] = []
        if restingHR > 0 { physio.append("resting_hr=\(Int(restingHR))bpm") }
        let usedMaxHR = maxHR > 0 ? maxHR : (user.age > 0 ? Double(220 - user.age) : 0)
        if usedMaxHR > 0 {
            let tag = maxHR == 0 ? "(est from age)" : ""
            physio.append("max_hr=\(Int(usedMaxHR))bpm\(tag)")
        }
        if vo2Max > 0 { physio.append(String(format: "vo2max=%.1f ml/kg/min", vo2Max)) }
        if !physio.isEmpty { lines.append("Baseline: " + physio.joined(separator: "; ")) }

        // ── Training load ─────────────────────────────────────────────────────
        var load: [String] = []
        if weeklyAvgKm > 0    { load.append(String(format: "%.0fkm/wk avg", weeklyAvgKm)) }
        if longestRunKm > 0   { load.append(String(format: "longest=%.1fkm", longestRunKm)) }
        if recentRunCount > 0 { load.append("\(recentRunCount) runs last 90d") }
        if !load.isEmpty { lines.append("Training: " + load.joined(separator: ", ")) }

        // ── Typical paces ─────────────────────────────────────────────────────
        var paces: [String] = []
        if typicalEasyPaceMinPerKm > 0 { paces.append("easy≈\(fmt(typicalEasyPaceMinPerKm))/km") }
        if typicalHardPaceMinPerKm > 0 { paces.append("tempo≈\(fmt(typicalHardPaceMinPerKm))/km") }
        if !paces.isEmpty { lines.append("Typical paces: " + paces.joined(separator: ", ")) }

        return "Runner profile — " + lines.joined(separator: ". ") + "."
    }

    private func fmt(_ minPerKm: Double) -> String {
        let m = Int(minPerKm)
        let s = Int((minPerKm - Double(m)) * 60)
        return String(format: "%d:%02d", m, s)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - RunnerProfileBuilder
// ─────────────────────────────────────────────────────────────────────────────

/// Queries HealthKit to build a RunnerProfile asynchronously.
/// Call once per app launch (or when the user taps Refresh in ProfileView).
struct RunnerProfileBuilder {

    private let store = HKHealthStore()

    func build() async -> RunnerProfile {
        var profile = RunnerProfile()

        let ninetyDaysAgo = Calendar.current.date(byAdding: .day, value: -90, to: Date())!

        // Fetch resting HR, VO₂ max, and workout stats in parallel
        async let hr    = fetchRestingHR()
        async let vo2   = fetchVO2Max()
        async let stats = fetchWorkoutStats(since: ninetyDaysAgo)
        // Peak HR uses HKStatisticsQuery (max only, no sample loading) — also parallel
        async let peak  = fetchPeakHRDuringRuns(since: ninetyDaysAgo)

        profile.restingHR               = await hr
        profile.vo2Max                  = await vo2
        profile.maxHR                   = await peak
        let s                           = await stats
        profile.weeklyAvgKm             = s.weeklyAvgKm
        profile.longestRunKm            = s.longestRunKm
        profile.recentRunCount          = s.recentRunCount
        profile.typicalEasyPaceMinPerKm = s.typicalEasyPaceMinPerKm
        profile.typicalHardPaceMinPerKm = s.typicalHardPaceMinPerKm

        return profile
    }

    // ── Resting Heart Rate (30-day average) ───────────────────────────────────

    private func fetchRestingHR() async -> Double {
        guard let type = HKQuantityType.quantityType(forIdentifier: .restingHeartRate) else { return 0 }
        return await withCheckedContinuation { cont in
            let start = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
            let pred  = HKQuery.predicateForSamples(withStart: start, end: Date(), options: .strictStartDate)
            let sort  = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let q = HKSampleQuery(sampleType: type, predicate: pred, limit: 30, sortDescriptors: [sort]) { _, samples, error in
                if let error { print("⚠️ Resting HR query error: \(error.localizedDescription)") }
                guard let qs = samples as? [HKQuantitySample], !qs.isEmpty else {
                    print("⚠️ No resting HR samples found (Garmin may not sync this, or permission denied)")
                    cont.resume(returning: 0); return
                }
                let avg = qs
                    .map { $0.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute())) }
                    .reduce(0, +) / Double(qs.count)
                print("❤️ Resting HR: \(Int(avg)) bpm (avg of \(qs.count) samples)")
                cont.resume(returning: avg)
            }
            store.execute(q)
        }
    }

    // ── VO₂ Max (most recent sample) ─────────────────────────────────────────

    private func fetchVO2Max() async -> Double {
        guard let type = HKQuantityType.quantityType(forIdentifier: .vo2Max) else { return 0 }
        return await withCheckedContinuation { cont in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
            let q = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, _ in
                guard let sample = (samples as? [HKQuantitySample])?.first else {
                    cont.resume(returning: 0); return
                }
                // VO₂ max unit: mL/(kg·min)
                let unit = HKUnit.literUnit(with: .milli)
                    .unitDivided(by: HKUnit.gramUnit(with: .kilo).unitMultiplied(by: HKUnit.minute()))
                cont.resume(returning: sample.quantity.doubleValue(for: unit))
            }
            store.execute(q)
        }
    }

    // ── Peak HR during runs (HKStatisticsQuery — max only, no sample enumeration) ──

    private func fetchPeakHRDuringRuns(since: Date) async -> Double {
        guard let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return 0 }
        return await withCheckedContinuation { cont in
            let pred = HKQuery.predicateForSamples(withStart: since, end: Date(), options: .strictStartDate)
            // .discreteMax tells HealthKit to compute just the maximum without loading every sample
            let q = HKStatisticsQuery(
                quantityType:              hrType,
                quantitySamplePredicate:   pred,
                options:                   .discreteMax
            ) { _, stats, error in
                if let error { print("⚠️ Peak HR query error: \(error.localizedDescription)") }
                let unit  = HKUnit.count().unitDivided(by: .minute())
                let maxHR = stats?.maximumQuantity()?.doubleValue(for: unit) ?? 0
                print("❤️ Peak HR in 90d: \(Int(maxHR)) bpm")
                cont.resume(returning: maxHR)
            }
            store.execute(q)
        }
    }

    // ── Workout History (last 90 days of running workouts) ────────────────────

    private struct WorkoutStats {
        var weeklyAvgKm:             Double = 0
        var longestRunKm:            Double = 0
        var recentRunCount:          Int    = 0
        var typicalEasyPaceMinPerKm: Double = 0
        var typicalHardPaceMinPerKm: Double = 0
    }

    private func fetchWorkoutStats(since: Date) async -> WorkoutStats {
        return await withCheckedContinuation { cont in
            let pred = HKQuery.predicateForSamples(
                withStart: since, end: Date(), options: .strictStartDate)
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)

            let q = HKSampleQuery(
                sampleType:      HKObjectType.workoutType(),
                predicate:       pred,
                limit:           HKObjectQueryNoLimit,
                sortDescriptors: [sort]
            ) { _, samples, error in
                if let error {
                    print("⚠️ Workout query error: \(error.localizedDescription)")
                }

                guard let workouts = samples as? [HKWorkout] else {
                    print("⚠️ HealthKit returned no workout samples (authorization may be missing)")
                    cont.resume(returning: WorkoutStats()); return
                }

                // Log every activity type found — useful for diagnosing Garmin sync issues
                let typeCounts = Dictionary(grouping: workouts) { "\($0.workoutActivityType.rawValue)" }
                    .mapValues { $0.count }
                print("🏃 HealthKit: \(workouts.count) workouts in 90d, types: \(typeCounts)")

                // Primary: explicitly-tagged running workouts
                var runs = workouts.filter { $0.workoutActivityType == .running }

                // Fallback: Garmin occasionally syncs runs as .other or .walking.
                // Accept any workout whose average pace falls in a running range (3.5–12.5 min/km).
                if runs.isEmpty {
                    runs = workouts.filter { w in
                        guard let d = w.totalDistance?.doubleValue(for: .meter()),
                              d > 500, w.duration > 0 else { return false }
                        let minPerKm = (w.duration / 60.0) / (d / 1000.0)
                        return (3.5...12.5).contains(minPerKm)
                    }
                    if !runs.isEmpty {
                        print("🏃 Fallback: using \(runs.count) running-pace workouts (not .running type)")
                    }
                }

                guard !runs.isEmpty else {
                    print("⚠️ No running workouts found in HealthKit — check Apple Health permissions")
                    cont.resume(returning: WorkoutStats()); return
                }
                print("🏃 Running workouts used: \(runs.count)")

                var stats = WorkoutStats()
                stats.recentRunCount = runs.count

                // Longest run (peak HR now fetched separately via HKStatisticsQuery)
                let distancesKm: [Double] = runs.compactMap { w -> Double? in
                    guard let d = w.totalDistance?.doubleValue(for: .meter()), d > 100 else { return nil }
                    return d / 1000.0
                }
                stats.longestRunKm = distancesKm.max() ?? 0

                // Weekly avg km (last 28 days / 4 weeks)
                let fourWeeksAgo = Calendar.current.date(byAdding: .day, value: -28, to: Date())!
                let recentKm = runs
                    .filter { $0.startDate >= fourWeeksAgo }
                    .compactMap { $0.totalDistance?.doubleValue(for: .meter()) }
                    .reduce(0, +) / 1000.0
                stats.weeklyAvgKm = recentKm / 4.0

                // Pace distribution (min/km) — split into easy and tempo bands
                let paces: [Double] = runs.compactMap { w -> Double? in
                    guard
                        let d = w.totalDistance?.doubleValue(for: .meter()), d > 500,
                        w.duration > 0
                    else { return nil }
                    let minPerKm = (w.duration / 60.0) / (d / 1000.0)
                    return (3.0...20.0).contains(minPerKm) ? minPerKm : nil
                }.sorted()

                if !paces.isEmpty {
                    let mid = paces.count / 2
                    // Slower half → typical easy pace
                    let slowHalf = Array(paces[mid...])
                    stats.typicalEasyPaceMinPerKm = slowHalf[slowHalf.count / 2]
                    // Faster half → typical tempo pace
                    let fastHalf = Array(paces[..<mid])
                    if !fastHalf.isEmpty {
                        stats.typicalHardPaceMinPerKm = fastHalf[fastHalf.count / 2]
                    }
                }

                cont.resume(returning: stats)
            }
            self.store.execute(q)
        }
    }
}
