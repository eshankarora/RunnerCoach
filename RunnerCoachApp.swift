import SwiftUI

/// App entry point. All dependencies are wired through AppContainer (composition root).
@main
struct RunnerCoachApp: App {

    @StateObject private var container = AppContainer()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(container.healthKitManager)
                .environmentObject(container.telemetryModel)
                .environmentObject(container.settingsStore)
                .environmentObject(container.speechSynthesizer)
                .environmentObject(container.locationManager)
                .environmentObject(container.bleHeartRateManager)
                .environmentObject(container.coachingLoop)
                .environmentObject(container.runHistoryStore)
                .environmentObject(container.userProfileStore)
        }
    }
}
