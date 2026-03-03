import SwiftUI

/// Settings screen: cue interval, coaching tone, goal, privacy toggle.
struct SettingsView: View {

    @EnvironmentObject var settings:  SettingsStore
    @EnvironmentObject var telemetry: TelemetryModel

    var body: some View {
        Form {

            // ── Race Distance ──────────────────────────────────────────────
            Section("Race Distance") {
                Picker("Target", selection: $telemetry.targetDistanceKm) {
                    Text("No target").tag(0.0)
                    Text("5 km").tag(5.0)
                    Text("10 km").tag(10.0)
                    Text("Half Marathon (21.1 km)").tag(21.1)
                    Text("Marathon (42.2 km)").tag(42.2)
                }
                .pickerStyle(.menu)
                if telemetry.targetDistanceKm > 0 {
                    Text("Claude will give race-aware pacing cues based on how far you have left.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Set a target distance to get race-aware coaching.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // ── Run Goal ──────────────────────────────────────────────────
            Section("Run Goal") {
                Picker("Goal", selection: $telemetry.goal) {
                    ForEach(RunGoal.allCases) { goal in
                        Text(goal.rawValue).tag(goal)
                    }
                }
                .pickerStyle(.menu)
                Text("Sets the coaching context for every AI prompt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // ── Coaching Style ────────────────────────────────────────────
            Section("Coaching Style") {
                Picker("Tone", selection: $settings.coachingTone) {
                    ForEach(CoachingTone.allCases) { tone in
                        Text(tone.rawValue).tag(tone)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Cue Interval")
                        Spacer()
                        Text(formatInterval(settings.cueIntervalSeconds))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $settings.cueIntervalSeconds, in: 30...600, step: 30)
                }

                toneDescription
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // ── Privacy ───────────────────────────────────────────────────
            Section {
                Toggle("Derived-only mode", isOn: $settings.derivedOnly)
                Text("When on, only anonymised aggregated stats are sent to the AI. No timestamps, raw GPS, or identifiable series.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Label("Privacy", systemImage: "lock.shield.fill")
            }

            // ── API Config ────────────────────────────────────────────────
            Section("API Config") {
                LabeledContent("Model", value: AppConfig.shared.modelID)
                LabeledContent("Host",  value: AppConfig.shared.baseURL.host ?? "—")
                Text("To switch between Claude and OpenAI, edit Secrets.plist and restart.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
    }

    // ─────────────────────────────────────────────────────────────────────────

    private func formatInterval(_ secs: Double) -> String {
        let s = Int(secs)
        if s < 60 { return "\(s) s" }
        let m = s / 60; let r = s % 60
        return r == 0 ? "\(m) min" : "\(m)m \(r)s"
    }

    private var toneDescription: Text {
        switch settings.coachingTone {
        case .calm:
            return Text("Calm — soft, encouraging cues.")
        case .strict:
            return Text("Strict — short, direct, no filler.")
        case .pro:
            return Text("Pro — technical cues: HR zones, cadence targets, drift.")
        }
    }
}

#Preview {
    NavigationStack {
        SettingsView()
            .environmentObject(SettingsStore())
            .environmentObject(TelemetryModel())
    }
}
