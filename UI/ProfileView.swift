import SwiftUI

/// Profile screen: manually-entered runner info + HealthKit-derived fitness stats.
/// Both feed Claude's system prompt for personalised coaching cues.
struct ProfileView: View {

    @EnvironmentObject var profileStore: UserProfileStore
    @EnvironmentObject var loop:         CoachingLoop
    @EnvironmentObject var healthKit:    HealthKitManager

    // ── Local draft avoids the nested-@EnvironmentObject-struct binding bug ───
    // We copy profileStore.profile into draft on appear, then write back on Save.
    @State private var draft       = UserProfile()
    @State private var isRefreshing = false
    @State private var saved        = false      // brief "Saved ✓" feedback

    var body: some View {
        Form {

            // ── Personal Info ─────────────────────────────────────────────────
            Section {
                HStack {
                    Text("Name")
                    Spacer()
                    TextField("Your name", text: $draft.name)
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(.secondary)
                        .submitLabel(.done)
                }

                Stepper(
                    draft.age > 0 ? "Age: \(draft.age)" : "Age: not set",
                    value: $draft.age,
                    in: 10...100
                )

                Picker("Gender", selection: $draft.gender) {
                    ForEach(Gender.allCases) { g in Text(g.rawValue).tag(g) }
                }

                HStack {
                    Text("Weight")
                    Spacer()
                    TextField("0", value: $draft.weightKg,
                              format: .number.precision(.fractionLength(1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 70)
                    Text("kg").foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Picker("Fitness Level", selection: $draft.fitnessLevel) {
                        ForEach(FitnessLevel.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    Text(draft.fitnessLevel.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            } header: {
                Label("Your Profile", systemImage: "person.fill")
            } footer: {
                Text("This personalises every coaching cue Claude gives you.")
            }

            // ── HealthKit Fitness Stats ────────────────────────────────────────
            Section {
                if isRefreshing {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Loading from Apple Health…")
                            .foregroundStyle(.secondary)
                    }
                } else if loop.runnerProfile.isAvailable {
                    let rp = loop.runnerProfile
                    if rp.restingHR > 0 {
                        ProfileStatRow(label: "Resting HR",
                                       value: "\(Int(rp.restingHR)) bpm")
                    }
                    if rp.maxHR > 0 {
                        ProfileStatRow(label: "Peak HR (from workouts)",
                                       value: "\(Int(rp.maxHR)) bpm")
                    } else if draft.age > 0 {
                        ProfileStatRow(label: "Est. Max HR (220 − age)",
                                       value: "\(220 - draft.age) bpm")
                    }
                    if rp.vo2Max > 0 {
                        ProfileStatRow(label: "VO₂ Max",
                                       value: String(format: "%.1f ml/kg/min", rp.vo2Max))
                    }
                    if rp.weeklyAvgKm > 0 {
                        ProfileStatRow(label: "Weekly avg (last 4 wks)",
                                       value: String(format: "%.0f km/wk", rp.weeklyAvgKm))
                    }
                    if rp.longestRunKm > 0 {
                        ProfileStatRow(label: "Longest run (last 90d)",
                                       value: String(format: "%.1f km", rp.longestRunKm))
                    }
                    if rp.recentRunCount > 0 {
                        ProfileStatRow(label: "Runs (last 90 days)",
                                       value: "\(rp.recentRunCount)")
                    }
                    if rp.typicalEasyPaceMinPerKm > 0 {
                        ProfileStatRow(label: "Typical easy pace",
                                       value: formatPace(rp.typicalEasyPaceMinPerKm) + " /km")
                    }
                    if rp.typicalHardPaceMinPerKm > 0 {
                        ProfileStatRow(label: "Typical tempo pace",
                                       value: formatPace(rp.typicalHardPaceMinPerKm) + " /km")
                    }
                } else {
                    Text("No workout data found. Make sure Apple Health has access to Workouts and your Garmin is syncing.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Button {
                    Task { await refresh() }
                } label: {
                    Label(isRefreshing ? "Loading…" : "Refresh from Apple Health",
                          systemImage: "arrow.clockwise")
                }
                .disabled(isRefreshing)

            } header: {
                Label("Fitness Data (Apple Health)", systemImage: "heart.fill")
            } footer: {
                Text("Your Garmin data syncs here automatically. Data stays on-device — Claude only sees anonymised summaries.")
                    .font(.caption2)
            }

            // ── What Claude sees ──────────────────────────────────────────────
            if loop.runnerProfile.isAvailable || draft.hasData {
                Section("What Claude sees") {
                    let preview = loop.runnerProfile.systemPromptContext(user: draft)
                    Text(preview.isEmpty ? "Fill in your profile above." : preview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Profile")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(saved ? "Saved ✓" : "Save") {
                    commitSave()
                }
                .fontWeight(.semibold)
                .foregroundStyle(saved ? .green : .blue)
            }
        }
        // Populate draft from persisted profile when view appears
        .onAppear {
            draft = profileStore.profile
        }
        // Auto-save when navigating away so tapping Save is optional
        .onDisappear {
            commitSave()
        }
    }

    // ─────────────────────────────────────────────────────────────────────────

    private func commitSave() {
        // Push draft → store, persist to UserDefaults, update CoachingLoop
        profileStore.profile = draft
        profileStore.save()
        loop.updateProfiles(runner: loop.runnerProfile, user: draft)

        // Brief visual confirmation
        withAnimation {
            saved = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { saved = false }
        }
    }

    private func refresh() async {
        isRefreshing = true
        // Re-request authorization so any types added after first install get prompted.
        await healthKit.requestAuthorization()
        let runner = await RunnerProfileBuilder().build()
        loop.updateProfiles(runner: runner, user: draft)
        isRefreshing = false
    }

    private func formatPace(_ minPerKm: Double) -> String {
        let m = Int(minPerKm)
        let s = Int((minPerKm - Double(m)) * 60)
        return String(format: "%d:%02d", m, s)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Profile Stat Row
// ─────────────────────────────────────────────────────────────────────────────

struct ProfileStatRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .foregroundStyle(.primary)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .fontWeight(.medium)
        }
    }
}
