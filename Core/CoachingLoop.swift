import Foundation

/// Orchestrates the coaching cycle:
///   1. Wait for the configured interval (default 60 s)
///   2. Sample current telemetry
///   3. Call LLM API → parse cue
///   4. On failure → FailSafeCoach rules
///   5. Deduplicate → speak via SpeechSynthesizer
///
/// Runs as a Swift concurrency Task on the main actor so UI updates are safe.
@MainActor
final class CoachingLoop: ObservableObject {

    @Published var lastCue:      String = ""
    @Published var lastError:    String?
    @Published var isRunning     = false
    @Published var callCount     = 0           // total successful LLM calls
    @Published var runnerProfile = RunnerProfile()
    @Published var userProfile   = UserProfile()

    private let telemetry:    TelemetryModel
    private var llmClient:    LLMClient
    private let speech:       SpeechSynthesizer
    private let failSafe:     FailSafeCoach
    private let settings:     SettingsStore

    private var loopTask:     Task<Void, Never>?
    private var lastSpokenCue = ""

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Init
    // ─────────────────────────────────────────────────────────────────────────

    init(
        telemetryModel:    TelemetryModel,
        llmClient:         LLMClient,
        speechSynthesizer: SpeechSynthesizer,
        failSafeCoach:     FailSafeCoach,
        settings:          SettingsStore
    ) {
        self.telemetry = telemetryModel
        self.llmClient = llmClient
        self.speech    = speechSynthesizer
        self.failSafe  = failSafeCoach
        self.settings  = settings
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Control
    // ─────────────────────────────────────────────────────────────────────────

    func start() {
        guard !isRunning else { return }
        isRunning = true
        lastError = nil
        loopTask  = Task { await runLoop() }
    }

    func stop() {
        loopTask?.cancel()
        loopTask  = nil
        isRunning = false
    }

    /// Call when the coaching tone changes in Settings so the next cue uses the new persona.
    func updateLLMClient(_ client: LLMClient) {
        llmClient = client
    }

    /// Called by AppContainer after HealthKit data is fetched, and by ProfileView on save/refresh.
    func updateProfiles(runner: RunnerProfile, user: UserProfile) {
        runnerProfile = runner
        userProfile   = user
    }

    /// Exposes LLM client for one-off voice queries from the dashboard.
    var llmClientForVoice: LLMClient { llmClient }

    /// Current runner profile context string for voice Q&A system prompts.
    var profileContextForVoice: String {
        runnerProfile.systemPromptContext(user: userProfile)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Loop
    // ─────────────────────────────────────────────────────────────────────────

    private func runLoop() async {
        while !Task.isCancelled {
            // Sleep first: gives the runner time to settle before the first cue.
            // Task.sleep suspends the Task without blocking the main thread.
            let interval = settings.cueIntervalSeconds
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))

            guard !Task.isCancelled else { break }
            guard telemetry.sessionActive else { continue }

            await deliverCue()
        }
    }

    private func deliverCue() async {
        let snapshot = telemetry.snapshot()

        // Skip if we have no meaningful HR data yet (sensor not connected / no HealthKit data)
        guard snapshot.heartRate > 40 else { return }

        let cue: String

        do {
            let profileContext = runnerProfile.systemPromptContext(user: userProfile)
            cue = try await llmClient.fetchCoachingCue(
                snapshot:       snapshot,
                recentCues:     telemetry.recentCues,
                derivedOnly:    settings.derivedOnly,
                profileContext: profileContext,
                tone:           settings.coachingTone   // read fresh each call — tone changes apply immediately
            )
            lastError = nil
            callCount += 1
        } catch {
            // LLM unavailable → fall back to rule-based coach
            lastError = error.localizedDescription
            guard let fallback = failSafe.cue(for: snapshot) else { return }
            cue = fallback
        }

        // Deduplication: don't speak the exact same sentence back-to-back
        guard cue != lastSpokenCue else { return }
        lastSpokenCue = cue
        lastCue       = cue

        telemetry.appendCue(cue)
        speech.speak(cue)
    }
}
