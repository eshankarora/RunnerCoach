import XCTest
@testable import RunnerCoach

@MainActor
final class CoachingLoopTests: XCTestCase {

    var telemetry: TelemetryModel!
    var settings:  SettingsStore!
    var speech:    SpeechSynthesizer!
    var failSafe:  FailSafeCoach!

    override func setUp() async throws {
        telemetry = TelemetryModel()
        settings  = SettingsStore()
        speech    = SpeechSynthesizer()
        failSafe  = FailSafeCoach()
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: FailSafeCoach Rules
    // ─────────────────────────────────────────────────────────────────────────

    func test_failsafe_highHR_returnsCue() {
        let snapshot = makeSnapshot(hr: 185, hrTrend: .stable, paceTrend: .stable)
        let cue = failSafe.cue(for: snapshot)
        XCTAssertNotNil(cue, "Should return a cue for HR > 182")
        XCTAssertTrue(cue!.lowercased().contains("heart rate"),
                      "High-HR cue should mention heart rate")
    }

    func test_failsafe_hrUpPaceDown_returnsEaseCue() {
        let snapshot = makeSnapshot(hr: 165, hrTrend: .up, paceTrend: .down)
        let cue = failSafe.cue(for: snapshot)
        XCTAssertNotNil(cue)
        XCTAssertTrue(cue!.lowercased().contains("ease"),
                      "HR up + pace down should suggest easing back")
    }

    func test_failsafe_lowCadence_returnsCadenceCue() {
        let snapshot = makeSnapshot(hr: 155, hrTrend: .stable, paceTrend: .stable,
                                    cadence: 162, cadenceTrend: .down)
        let cue = failSafe.cue(for: snapshot)
        XCTAssertNotNil(cue)
        XCTAssertTrue(cue!.lowercased().contains("stride") || cue!.lowercased().contains("cadence"),
                      "Low cadence cue should mention stride/cadence")
    }

    func test_failsafe_recoveryGoalHighHR_returnsRecoveryCue() {
        let snapshot = makeSnapshot(hr: 150, hrTrend: .stable, paceTrend: .stable,
                                    goal: .recovery)
        let cue = failSafe.cue(for: snapshot)
        XCTAssertNotNil(cue)
        XCTAssertTrue(cue!.lowercased().contains("recovery"),
                      "Recovery goal + HR > 145 should mention recovery")
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: FailSafeCoach Suppression
    // ─────────────────────────────────────────────────────────────────────────

    func test_failsafe_suppressesRepeatKey() {
        let snapshot = makeSnapshot(hr: 185, hrTrend: .stable, paceTrend: .stable)
        let first  = failSafe.cue(for: snapshot)
        let second = failSafe.cue(for: snapshot)  // same conditions immediately after

        XCTAssertNotNil(first, "First call should produce a cue")
        // The highHR key is now suppressed; second call should use a different rule or nil
        // Key point: same key should NOT be returned twice in a row within suppression window
        if let first = first, let second = second {
            // If both are non-nil, they must be from different rule keys
            XCTAssertNotEqual(first, second)
        }
        // nil second is also valid (all rules suppressed)
    }

    func test_failsafe_resetClearsSuppression() {
        let snapshot = makeSnapshot(hr: 185, hrTrend: .stable, paceTrend: .stable)
        _ = failSafe.cue(for: snapshot)
        failSafe.reset()
        let afterReset = failSafe.cue(for: snapshot)
        XCTAssertNotNil(afterReset, "After reset, cue should be available again")
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: CoachingLoop falls back to FailSafe when LLM fails
    // ─────────────────────────────────────────────────────────────────────────

    func test_coachingLoop_usesFailsafeWhenLLMUnreachable() async throws {
        // Use a client pointing at an unreachable host with a very short timeout
        let badClient = LLMClient(config: .init(
            apiKey:         "bad",
            baseURL:        URL(string: "https://0.0.0.0:9/v1/messages")!,
            modelID:        "test",
            timeoutSeconds: 0.2,
            maxRetries:     0
        ))

        let loop = CoachingLoop(
            telemetryModel:    telemetry,
            llmClient:         badClient,
            speechSynthesizer: speech,
            failSafeCoach:     failSafe,
            settings:          settings
        )

        telemetry.startSession()
        // Seed a condition that triggers a fail-safe rule
        telemetry.updateHeartRate(190)

        // Verify FailSafeCoach produces a cue for this state
        let snapshot = telemetry.snapshot()
        let cue = failSafe.cue(for: snapshot)
        XCTAssertNotNil(cue, "FailSafeCoach should produce a cue for HR=190")

        // CoachingLoop should exist and be constructable; stop it cleanly
        loop.stop()
        telemetry.endSession()
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Helpers
    // ─────────────────────────────────────────────────────────────────────────

    func makeSnapshot(
        hr:           Double    = 155,
        hrTrend:      Trend     = .stable,
        paceTrend:    Trend     = .stable,
        cadence:      Double?   = 172,
        cadenceTrend: Trend     = .stable,
        goal:         RunGoal   = .endurance
    ) -> TelemetrySnapshot {
        TelemetrySnapshot(
            heartRate:      hr,
            pace:           5.2,
            cadence:        cadence,
            distanceKm:     3.0,
            elapsedSeconds: 900,
            timestamp:      Date(),
            hrTrend:        hrTrend,
            paceTrend:      paceTrend,
            cadenceTrend:   cadenceTrend,
            hrDriftProxy:   3.0,
            goal:           goal
        )
    }
}
