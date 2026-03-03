import Foundation

/// Rule-based local coaching that fires when the LLM is unavailable.
/// Ensures runners always get guidance even without network or API access.
final class FailSafeCoach {

    /// Window during which a cue with the same rule key won't repeat.
    private let suppressionWindow: TimeInterval = 5 * 60  // 5 minutes
    private var lastFired: [String: Date] = [:]

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Public
    // ─────────────────────────────────────────────────────────────────────────

    /// Returns the highest-priority cue that isn't currently suppressed, or nil.
    func cue(for snapshot: TelemetrySnapshot) -> String? {
        for (text, key) in rules(for: snapshot) {
            if !isSuppressed(key) {
                fire(key)
                return text
            }
        }
        return nil
    }

    func reset() { lastFired.removeAll() }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Rules  (ordered by priority: safety first)
    // ─────────────────────────────────────────────────────────────────────────

    /// Returns (cue text, suppression key) pairs in priority order.
    private func rules(for s: TelemetrySnapshot) -> [(String, String)] {
        var results: [(String, String)] = []

        // ── Safety rules ───────────────────────────────────────────────────
        if s.heartRate > 182 {
            results.append(("Your heart rate is very high. Slow down and focus on your breathing.", "highHR"))
        }

        // ── Fatigue / drift rules ──────────────────────────────────────────
        if s.hrDriftProxy > 15 {
            results.append(("Back off and stabilise your effort for 3 minutes. Let your heart rate settle.", "hrDrift"))
        }

        if s.hrTrend == .up && s.paceTrend == .down {
            results.append(("Ease back 10 to 15 seconds per kilometre for the next 2 minutes.", "hrUpPaceDown"))
        }

        // ── Form cues ──────────────────────────────────────────────────────
        if let cadence = s.cadence, cadence < 170, s.cadenceTrend == .down {
            results.append(("Shorten your stride. Aim for 170 to 175 steps per minute.", "lowCadence"))
        }

        // ── Goal-specific cues ─────────────────────────────────────────────
        if s.goal == .endurance && s.heartRate > 165 {
            results.append(("For endurance, ease back to keep your heart rate below 165.", "enduranceHR"))
        }

        if s.goal == .recovery && s.heartRate > 145 {
            results.append(("Recovery run — keep it easy. Heart rate below 145.", "recoveryHR"))
        }

        // ── Default cue (something is better than silence) ────────────────
        if results.isEmpty && s.heartRate > 100 {
            results.append(("Stay relaxed. Loose shoulders, steady breathing, consistent cadence.", "goodForm"))
        }

        return results
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Suppression
    // ─────────────────────────────────────────────────────────────────────────

    private func isSuppressed(_ key: String) -> Bool {
        guard let last = lastFired[key] else { return false }
        return Date().timeIntervalSince(last) < suppressionWindow
    }

    private func fire(_ key: String) {
        lastFired[key] = Date()
    }
}
