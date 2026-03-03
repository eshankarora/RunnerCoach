import SwiftUI
import Speech
import AVFoundation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Design Tokens
// ─────────────────────────────────────────────────────────────────────────────

private let rcBlue   = Color(red: 0.20, green: 0.45, blue: 1.00)
private let rcPurple = Color(red: 0.42, green: 0.18, blue: 0.90)
private let rcBgTop  = Color(red: 0.04, green: 0.06, blue: 0.18)
private let rcBgBot  = Color(red: 0.02, green: 0.02, blue: 0.08)

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - ContentView
// ─────────────────────────────────────────────────────────────────────────────

/// Root view: four-tab app with Run, History, Settings, Profile.
struct ContentView: View {

    @EnvironmentObject var healthKitManager:  HealthKitManager
    @EnvironmentObject var locationManager:   LocationManager
    @EnvironmentObject var speechSynthesizer: SpeechSynthesizer
    @EnvironmentObject var bleManager:        BLEHeartRateManager

    var body: some View {
        TabView {
            // ── Run ────────────────────────────────────────────────────────
            RunHomeTab()
                .tabItem { Label("Run", systemImage: "figure.run") }

            // ── History ────────────────────────────────────────────────────
            NavigationStack {
                HistoryView()
            }
            .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }

            // ── Settings ───────────────────────────────────────────────────
            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("Settings", systemImage: "gearshape.fill") }

            // ── Profile ────────────────────────────────────────────────────
            NavigationStack {
                ProfileView()
            }
            .tabItem { Label("Profile", systemImage: "person.fill") }
        }
        .task {
            if !healthKitManager.isAuthorized {
                await healthKitManager.requestAuthorization()
            }
            if locationManager.authorizationStatus == .notDetermined {
                locationManager.requestAuthorization()
            }
            // Request mic + speech recognition up-front so the dialog doesn't
            // pop up mid-run when the user first tries to ask the AI a question.
            await requestVoicePermissions()
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Voice permission helper
// ─────────────────────────────────────────────────────────────────────────────

private func requestVoicePermissions() async {
    let speechStatus = await withCheckedContinuation { cont in
        SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
    }
    guard speechStatus == .authorized else { return }
    if #available(iOS 17.0, *) {
        _ = await AVAudioApplication.requestRecordPermission()
    } else {
        _ = await withCheckedContinuation { cont in
            AVAudioSession.sharedInstance().requestRecordPermission { cont.resume(returning: $0) }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Run Home Tab
// ─────────────────────────────────────────────────────────────────────────────

struct RunHomeTab: View {

    @EnvironmentObject var healthKitManager:  HealthKitManager
    @EnvironmentObject var locationManager:   LocationManager
    @EnvironmentObject var speechSynthesizer: SpeechSynthesizer
    @EnvironmentObject var bleManager:        BLEHeartRateManager

    @State private var showPermissions = false

    var body: some View {
        NavigationStack {
            ZStack {
                // ── Full-screen dark gradient background ───────────────────
                LinearGradient(
                    colors: [rcBgTop, rcBgBot],
                    startPoint: .top, endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack(spacing: 0) {
                    Spacer(minLength: 16)
                    logoSection
                    Spacer(minLength: 0)
                    statusSection
                        .padding(.horizontal, 20)
                    Spacer(minLength: 0)
                    actionButtons
                        .padding(.horizontal, 20)
                        .padding(.bottom, 30)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showPermissions) {
                PermissionView()
            }
        }
        .colorScheme(.dark)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Logo
    // ─────────────────────────────────────────────────────────────────────────

    private var logoSection: some View {
        VStack(spacing: 18) {
            // Gradient circle with soft outer glow
            ZStack {
                Circle()
                    .fill(rcBlue.opacity(0.22))
                    .frame(width: 152, height: 152)
                    .blur(radius: 24)
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [rcBlue, rcPurple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 112, height: 112)
                    .shadow(color: rcBlue.opacity(0.62), radius: 26, x: 0, y: 12)
                Image(systemName: "figure.run")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 7) {
                Text("RunnerCoach")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("AI-powered voice coaching")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.48))
            }
        }
        .padding(.vertical, 8)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Status
    // ─────────────────────────────────────────────────────────────────────────

    private var statusSection: some View {
        VStack(spacing: 0) {
            StatusRow(
                icon:   "heart.fill",
                label:  "Apple Health",
                status: healthKitManager.isAuthorized ? "Connected" : "Not authorized",
                color:  healthKitManager.isAuthorized ? .green : .orange
            )
            rowDivider
            StatusRow(
                icon:   "location.fill",
                label:  "Location",
                status: locationManager.authorizationStatus == .authorizedWhenInUse
                            ? "Ready" : "Not authorized",
                color:  locationManager.authorizationStatus == .authorizedWhenInUse
                            ? .green : .orange
            )
            rowDivider
            StatusRow(
                icon:   bleManager.connectionState.symbolName,
                label:  "Garmin Watch",
                status: bleManager.connectionState.displayText,
                color:  bleManager.connectionState.isConnected ? .green : .orange
            )
            if let err = healthKitManager.lastError {
                rowDivider
                StatusRow(icon: "exclamationmark.triangle.fill",
                          label: "Error", status: err, color: .red)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 20)
                        .stroke(Color.white.opacity(0.10), lineWidth: 1)
                )
        )
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.08))
            .frame(height: 0.5)
            .padding(.leading, 66)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Buttons
    // ─────────────────────────────────────────────────────────────────────────

    @ViewBuilder
    private var actionButtons: some View {
        VStack(spacing: 12) {
            // ── Start Run (gradient)
            NavigationLink(destination: RunDashboardView()) {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                    Text("Start Run").fontWeight(.bold)
                }
                .font(.title3)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 17)
                .background(
                    LinearGradient(
                        colors: [rcBlue, rcPurple],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: rcBlue.opacity(0.52), radius: 16, x: 0, y: 7)
            }

            // ── Speak Test (ghost / outlined)
            Button { speechSynthesizer.speakTest() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.wave.2.fill")
                    Text("Speak Test")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .foregroundStyle(.white.opacity(0.68))
                .background(Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
            }

            // ── Grant Permissions (only when HealthKit not authorized)
            if !healthKitManager.isAuthorized {
                Button { showPermissions = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.shield.fill")
                        Text("Grant Permissions")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .foregroundStyle(.orange)
                    .background(Color.orange.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.orange.opacity(0.30), lineWidth: 1)
                    )
                }
            }
        }
        .padding(.top, 8)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Status Row
// ─────────────────────────────────────────────────────────────────────────────

struct StatusRow: View {
    let icon:   String
    let label:  String
    let status: String
    let color:  Color

    var body: some View {
        HStack(spacing: 14) {
            // Icon in a tinted circle
            ZStack {
                Circle()
                    .fill(color.opacity(0.18))
                    .frame(width: 36, height: 36)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text(label)
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(status)
                .font(.caption.bold())
                .foregroundStyle(color)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Preview
// ─────────────────────────────────────────────────────────────────────────────

#Preview {
    let telemetry = TelemetryModel()
    let speech    = SpeechSynthesizer()
    let hk        = HealthKitManager(telemetryModel: telemetry)
    let loc       = LocationManager(telemetryModel: telemetry)
    let history   = RunHistoryStore()
    let ble       = BLEHeartRateManager(telemetryModel: telemetry)

    return ContentView()
        .environmentObject(hk)
        .environmentObject(loc)
        .environmentObject(speech)
        .environmentObject(history)
        .environmentObject(ble)
}
