import SwiftUI

/// Onboarding screen that explains and requests HealthKit + Location permissions.
/// Present this as a sheet when permissions are not yet granted.
struct PermissionView: View {

    @EnvironmentObject var healthKitManager: HealthKitManager
    @EnvironmentObject var locationManager:  LocationManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 32) {
                Spacer()

                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.system(size: 80))
                    .foregroundStyle(.blue)

                VStack(spacing: 12) {
                    Text("Permissions Needed")
                        .font(.title.bold())
                    Text("RunnerCoach reads live running metrics from Apple Health and uses location to keep coaching active while you run.")
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 24)
                }

                // ── Permission rows ────────────────────────────────────────
                VStack(spacing: 14) {
                    PermissionRow(
                        icon:        "heart.fill",
                        color:       .red,
                        title:       "Apple Health",
                        description: "Heart rate, distance, cadence and active energy (read-only). Your health data never leaves your device unless you opt in to AI coaching."
                    )
                    PermissionRow(
                        icon:        "location.fill",
                        color:       .blue,
                        title:       "Location (When In Use)",
                        description: "Keeps the app running in the background so you receive cues with the screen locked. Also provides pace when HealthKit data lags."
                    )
                }
                .padding(.horizontal)

                Spacer()

                // ── Actions ────────────────────────────────────────────────
                VStack(spacing: 12) {
                    Button {
                        Task {
                            await healthKitManager.requestAuthorization()
                            locationManager.requestAuthorization()
                            dismiss()
                        }
                    } label: {
                        Text("Grant Permissions")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(.blue)
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    Button("Maybe Later") { dismiss() }
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                .padding(.bottom, 32)
            }
            .navigationTitle("Setup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Permission Row
// ─────────────────────────────────────────────────────────────────────────────

struct PermissionRow: View {
    let icon:        String
    let color:       Color
    let title:       String
    let description: String

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

#Preview {
    PermissionView()
        .environmentObject(HealthKitManager(telemetryModel: TelemetryModel()))
        .environmentObject(LocationManager(telemetryModel: TelemetryModel()))
}
