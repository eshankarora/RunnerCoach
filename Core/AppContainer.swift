import Foundation

/// Composition root. Creates and wires all app dependencies in one place.
/// Held as a @StateObject in RunnerCoachApp so the graph lives for the app's lifetime.
@MainActor
final class AppContainer: ObservableObject {

    let settingsStore:        SettingsStore
    let telemetryModel:       TelemetryModel
    let speechSynthesizer:    SpeechSynthesizer
    let healthKitManager:     HealthKitManager
    let locationManager:      LocationManager
    let bleHeartRateManager:  BLEHeartRateManager
    let coachingLoop:         CoachingLoop
    let runHistoryStore:      RunHistoryStore
    let userProfileStore:     UserProfileStore

    private let runnerProfileKey = "rc.runnerProfile"

    init() {
        let settings  = SettingsStore()
        let telemetry = TelemetryModel()
        let speech    = SpeechSynthesizer()
        let hk        = HealthKitManager(telemetryModel: telemetry)
        let location  = LocationManager(telemetryModel: telemetry)
        let ble       = BLEHeartRateManager(telemetryModel: telemetry)
        let llm       = LLMClient(appConfig: AppConfig.shared, tone: settings.coachingTone)
        let failSafe  = FailSafeCoach()
        let profiles  = UserProfileStore()
        let loop      = CoachingLoop(
            telemetryModel:    telemetry,
            llmClient:         llm,
            speechSynthesizer: speech,
            failSafeCoach:     failSafe,
            settings:          settings
        )

        self.settingsStore       = settings
        self.telemetryModel      = telemetry
        self.speechSynthesizer   = speech
        self.healthKitManager    = hk
        self.locationManager     = location
        self.bleHeartRateManager = ble
        self.coachingLoop        = loop
        self.runHistoryStore     = RunHistoryStore()
        self.userProfileStore    = profiles

        // ── Load cached RunnerProfile so Claude has context immediately ───────
        // Uses last-known HealthKit data; refreshed in background below.
        let cachedRunner: RunnerProfile
        if let data   = UserDefaults.standard.data(forKey: runnerProfileKey),
           let cached = try? JSONDecoder().decode(RunnerProfile.self, from: data) {
            cachedRunner = cached
            print("✅ RunnerProfile restored from cache: \(cached.recentRunCount) runs, " +
                  "resting_hr=\(Int(cached.restingHR))")
        } else {
            cachedRunner = RunnerProfile()
        }
        loop.updateProfiles(runner: cachedRunner, user: profiles.profile)

        // ── Refresh HealthKit data in background; update loop when ready ──────
        let key = runnerProfileKey
        Task {
            let runner = await RunnerProfileBuilder().build()
            loop.updateProfiles(runner: runner, user: profiles.profile)
            if let data = try? JSONEncoder().encode(runner) {
                UserDefaults.standard.set(data, forKey: key)
            }
            print("✅ RunnerProfile refreshed: \(runner.recentRunCount) runs, " +
                  "resting_hr=\(Int(runner.restingHR)), maxHR=\(Int(runner.maxHR))")
        }
    }
}
