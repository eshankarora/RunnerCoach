import SwiftUI

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Design helpers (dashboard-local)
// ─────────────────────────────────────────────────────────────────────────────

private let dashBgTop  = Color(red: 0.04, green: 0.06, blue: 0.18)
private let dashBgBot  = Color(red: 0.02, green: 0.02, blue: 0.08)

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Run Dashboard View
// ─────────────────────────────────────────────────────────────────────────────

/// The main run screen: large metric tiles, session controls, and last coaching cue.
struct RunDashboardView: View {

    @EnvironmentObject var telemetry:    TelemetryModel
    @EnvironmentObject var coachingLoop: CoachingLoop
    @EnvironmentObject var location:     LocationManager
    @EnvironmentObject var bleManager:   BLEHeartRateManager
    @EnvironmentObject var history:      RunHistoryStore
    @EnvironmentObject var speech:       SpeechSynthesizer

    @Environment(\.dismiss) private var dismiss

    /// Derived from TelemetryModel — survives back navigation and view recreation.
    private var sessionState: SessionState {
        if !telemetry.sessionActive { return .idle    }
        if  telemetry.isPaused      { return .paused  }
        return .running
    }

    @State private var completedRun: RunRecord?
    @State private var dashPage     = 0

    @StateObject private var voiceHandler = VoiceQueryHandler()

    enum SessionState { case idle, running, paused }

    var body: some View {
        ZStack {
            // ── Dark gradient behind everything ────────────────────────────
            LinearGradient(colors: [dashBgTop, dashBgBot],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            TabView(selection: $dashPage) {

                // ── Page 0: Live metrics ───────────────────────────────────
                ScrollView {
                    VStack(spacing: 14) {

                        BLEStatusPill(state: bleManager.connectionState)
                            .padding(.horizontal)

                        HRHeroCard(
                            hr:    telemetry.currentHR,
                            trend: telemetry.snapshot().hrTrend
                        )
                        .padding(.horizontal)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                            MetricTile(
                                icon:  "speedometer",
                                label: "Pace",
                                value: formatPace(telemetry.currentPace),
                                unit:  "/km",
                                color: paceColor(telemetry.currentPace),
                                trend: telemetry.snapshot().paceTrend
                            )
                            MetricTile(
                                icon:  "map.fill",
                                label: "Distance",
                                value: String(format: "%.2f", telemetry.totalDistanceKm),
                                unit:  "km",
                                color: .orange,
                                trend: .stable
                            )
                        }
                        .padding(.horizontal)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                            MetricTile(
                                icon:  "chart.line.uptrend.xyaxis",
                                label: "Avg Pace",
                                value: formatPace(telemetry.averagePaceMinPerKm),
                                unit:  "/km",
                                color: .teal,
                                trend: .stable
                            )
                            MetricTile(
                                icon:  "timer",
                                label: "Elapsed",
                                value: formatElapsed(telemetry.elapsedSeconds),
                                unit:  "",
                                color: .purple,
                                trend: .stable
                            )
                        }
                        .padding(.horizontal)

                        if telemetry.targetDistanceKm > 0 {
                            RaceProgressStrip(
                                distanceKm:  telemetry.totalDistanceKm,
                                targetKm:    telemetry.targetDistanceKm,
                                remainingKm: telemetry.remainingDistanceKm
                            )
                            .padding(.horizontal)
                        }

                        if !coachingLoop.lastCue.isEmpty {
                            CoachCueCard(cue: coachingLoop.lastCue)
                                .padding(.horizontal)
                        }

                        if sessionState != .idle {
                            VoiceAskCard(voiceHandler: voiceHandler) {
                                Task {
                                    await voiceHandler.stopListeningAndAsk(
                                        llmClient:      coachingLoop.llmClientForVoice,
                                        speech:         speech,
                                        snapshot:       telemetry.snapshot(),
                                        profileContext: coachingLoop.profileContextForVoice
                                    )
                                }
                            }
                            .padding(.horizontal)
                        }

                        if let err = coachingLoop.lastError {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text("LLM unavailable – using local rules. (\(err))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal)
                        }

                        Spacer(minLength: 24)

                        sessionControls
                            .padding(.horizontal)
                            .padding(.bottom, 40)
                    }
                    .padding(.top, 16)
                }
                .scrollContentBackground(.hidden)   // lets our gradient show through
                .tag(0)

                // ── Page 1: Route map ──────────────────────────────────────
                MapRunView(
                    coordinates:       telemetry.routeCoordinates,
                    courseCoordinates: BrightonHalfCourse.coordinates,
                    isSheet:           false
                )
                .tag(1)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
        }
        .navigationTitle(dashPage == 0 ? "Run Dashboard" : "Route Map")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(dashBgTop.opacity(0.95), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if dashPage == 1 {
                    Button {
                        withAnimation { dashPage = 0 }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                            Text("Dashboard")
                        }
                        .foregroundStyle(.white)
                    }
                } else if !telemetry.sessionActive {
                    Button { dismiss() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                            Text("Run")
                        }
                        .foregroundStyle(.white)
                    }
                }
            }
        }
        .sheet(item: $completedRun) { record in
            RunSummarySheet(record: record) {
                completedRun = nil
            }
        }
        .colorScheme(.dark)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Session Controls
    // ─────────────────────────────────────────────────────────────────────────

    @ViewBuilder
    private var sessionControls: some View {
        switch sessionState {

        case .idle:
            Button { startSession() } label: {
                Label("Start Run", systemImage: "play.fill")
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(
                        LinearGradient(colors: [.green, Color(red: 0.0, green: 0.75, blue: 0.55)],
                                       startPoint: .leading, endPoint: .trailing)
                    )
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .shadow(color: .green.opacity(0.48), radius: 12, x: 0, y: 6)
            }

        case .running:
            HStack(spacing: 12) {
                Button { pauseSession() } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            LinearGradient(
                                colors: [Color(red:1.0, green:0.75, blue:0.0), .orange],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .foregroundStyle(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
                Button { endSession() } label: {
                    Label("End", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            LinearGradient(
                                colors: [.red, Color(red:0.90, green:0.20, blue:0.30)],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
            }

        case .paused:
            HStack(spacing: 12) {
                Button { resumeSession() } label: {
                    Label("Resume", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            LinearGradient(colors: [.green, Color(red: 0.0, green: 0.75, blue: 0.55)],
                                           startPoint: .leading, endPoint: .trailing)
                        )
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .shadow(color: .green.opacity(0.40), radius: 10, x: 0, y: 5)
                }
                Button { endSession() } label: {
                    Label("End", systemImage: "stop.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            LinearGradient(
                                colors: [.red, Color(red:0.90, green:0.20, blue:0.30)],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }
            }
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Actions
    // ─────────────────────────────────────────────────────────────────────────

    private func startSession() {
        telemetry.startSession()
        location.startUpdates()
        speech.beginRun()
        coachingLoop.start()
    }

    private func pauseSession() {
        telemetry.pauseSession()
        coachingLoop.stop()
    }

    private func resumeSession() {
        telemetry.resumeSession()
        coachingLoop.start()
    }

    private func endSession() {
        let record = telemetry.buildRunRecord()
        telemetry.endSession()
        location.stopUpdates()
        coachingLoop.stop()
        speech.stopAll()
        if record.totalDistanceKm > 0.05 || record.durationSeconds > 30 {
            history.add(record)
            completedRun = record
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Formatting & Color Helpers
    // ─────────────────────────────────────────────────────────────────────────

    private func formatPace(_ minPerKm: Double) -> String {
        guard minPerKm > 0, minPerKm.isFinite else { return "--:--" }
        let m = Int(minPerKm)
        let s = Int((minPerKm - Double(m)) * 60)
        return String(format: "%d:%02d", m, s)
    }

    private func formatElapsed(_ secs: TimeInterval) -> String {
        let h = Int(secs) / 3600
        let m = (Int(secs) % 3600) / 60
        let s = Int(secs) % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    private func paceColor(_ pace: Double) -> Color {
        guard pace > 0 else { return .gray }
        switch pace {
        case ..<4.5:  return .red
        case ..<6.0:  return .green
        case ..<8.0:  return .blue
        default:      return .orange
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - HR Hero Card
// ─────────────────────────────────────────────────────────────────────────────

struct HRHeroCard: View {
    let hr:    Double
    let trend: Trend

    private var zone: (name: String, color: Color, fraction: Double) {
        switch hr {
        case ..<50:     return ("No Signal",         .gray,   0.00)
        case 50..<115:  return ("Zone 1 · Rest",     .gray,   0.15)
        case 115..<133: return ("Zone 2 · Aerobic",  .green,  0.40)
        case 133..<152: return ("Zone 3 · Tempo",    .yellow, 0.60)
        case 152..<170: return ("Zone 4 · Lactate",  .orange, 0.80)
        default:        return ("Zone 5 · Max",      .red,    1.00)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "heart.fill")
                    .foregroundStyle(zone.color)
                Text("Heart Rate")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                trendBadge
            }

            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(hr > 0 ? "\(Int(hr))" : "--")
                    .font(.system(size: 64, weight: .black, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundStyle(zone.color)
                    .contentTransition(.numericText())
                Text("bpm")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if hr >= 50 {
                VStack(alignment: .leading, spacing: 3) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary).frame(height: 7)
                            Capsule()
                                .fill(zone.color)
                                .frame(width: geo.size.width * zone.fraction, height: 7)
                                .animation(.easeInOut(duration: 0.6), value: zone.fraction)
                        }
                    }
                    .frame(height: 7)
                    Text(zone.name)
                        .font(.caption2.bold())
                        .foregroundStyle(zone.color)
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        // Coloured glow that matches the current HR zone
        .shadow(color: hr >= 115 ? zone.color.opacity(0.38) : .clear, radius: 18, x: 0, y: 5)
    }

    @ViewBuilder
    private var trendBadge: some View {
        switch trend {
        case .up:
            Image(systemName: "arrow.up.right")
                .font(.caption.bold()).foregroundStyle(.red)
        case .down:
            Image(systemName: "arrow.down.right")
                .font(.caption.bold()).foregroundStyle(.blue)
        case .stable:
            Image(systemName: "minus")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Race Progress Strip
// ─────────────────────────────────────────────────────────────────────────────

struct RaceProgressStrip: View {
    let distanceKm:  Double
    let targetKm:    Double
    let remainingKm: Double

    private var progress: Double { min(distanceKm / max(targetKm, 0.001), 1.0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Race Progress", systemImage: "flag.checkered")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(progress * 100))%  ·  \(String(format: "%.1f", remainingKm)) km left")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6).fill(.quaternary).frame(height: 10)
                    RoundedRectangle(cornerRadius: 6)
                        .fill(progressColor)
                        .frame(width: geo.size.width * progress, height: 10)
                        .animation(.easeInOut(duration: 0.8), value: progress)
                }
            }
            .frame(height: 10)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var progressColor: Color {
        switch progress {
        case ..<0.5:  return .orange
        case ..<0.8:  return .blue
        default:      return .green
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Coach Cue Card
// ─────────────────────────────────────────────────────────────────────────────

struct CoachCueCard: View {
    let cue: String

    var body: some View {
        HStack(spacing: 0) {
            // Orange left accent bar
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.orange)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "quote.bubble.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                    Text("Coach")
                        .font(.caption.bold())
                        .foregroundStyle(.orange)
                }
                Text(cue)
                    .font(.body)
                    .italic()
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 13)
            .padding(.horizontal, 14)
        }
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange.opacity(0.20), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Post-Run Summary Sheet
// ─────────────────────────────────────────────────────────────────────────────

struct RunSummarySheet: View {
    let record:    RunRecord
    let onDismiss: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(.green)
                        Text("Run Complete!")
                            .font(.title.bold())
                        Text(record.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 16)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                        SummaryStatCell(icon: "map.fill",          color: .orange, label: "Distance",
                            value: String(format: "%.2f km", record.totalDistanceKm))
                        SummaryStatCell(icon: "timer",             color: .purple, label: "Duration",
                            value: formatDuration(record.durationSeconds))
                        SummaryStatCell(icon: "speedometer",       color: .blue,   label: "Avg Pace",
                            value: formatPace(record.avgPaceMinPerKm))
                        SummaryStatCell(icon: "heart.fill",        color: .red,    label: "Avg HR",
                            value: record.avgHeartRate > 0 ? "\(Int(record.avgHeartRate)) bpm" : "--")
                        SummaryStatCell(icon: "heart.circle.fill", color: .pink,   label: "Peak HR",
                            value: record.maxHeartRate > 0 ? "\(Int(record.maxHeartRate)) bpm" : "--")
                        SummaryStatCell(icon: "quote.bubble.fill", color: .teal,   label: "AI Cues",
                            value: "\(record.cues.count) tips given")
                    }
                    .padding(.horizontal)

                    if !record.cues.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Coaching Cues", systemImage: "quote.bubble")
                                .font(.headline)
                                .padding(.horizontal)
                            ForEach(Array(record.cues.enumerated()), id: \.offset) { _, cue in
                                Text("· \(cue)")
                                    .font(.subheadline)
                                    .italic()
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal)
                            }
                        }
                        .padding(.vertical, 12)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
                        .padding(.horizontal)
                    }

                    Spacer(minLength: 32)
                }
            }
            .navigationTitle("Run Summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDismiss() }.fontWeight(.semibold)
                }
            }
        }
    }

    private func formatDuration(_ secs: TimeInterval) -> String {
        let h = Int(secs) / 3600
        let m = (Int(secs) % 3600) / 60
        let s = Int(secs) % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private func formatPace(_ minPerKm: Double) -> String {
        guard minPerKm > 0, minPerKm.isFinite else { return "--:-- /km" }
        let m = Int(minPerKm)
        let s = Int((minPerKm - Double(m)) * 60)
        return String(format: "%d:%02d /km", m, s)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Summary Stat Cell
// ─────────────────────────────────────────────────────────────────────────────

struct SummaryStatCell: View {
    let icon: String; let color: Color; let label: String; let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon).foregroundStyle(color)
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            Text(value).font(.headline).minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Voice Ask Card
// ─────────────────────────────────────────────────────────────────────────────

struct VoiceAskCard: View {
    @ObservedObject var voiceHandler: VoiceQueryHandler
    let onRelease: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Ask Coach", systemImage: "mic.fill")
                    .font(.caption.bold())
                    .foregroundStyle(voiceHandler.isListening ? .red : .purple)
                Spacer()
                if voiceHandler.isThinking {
                    ProgressView().scaleEffect(0.7)
                }
            }

            if voiceHandler.isListening {
                Text(voiceHandler.transcript.isEmpty ? "Listening…" : voiceHandler.transcript)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
            } else if !voiceHandler.lastAnswer.isEmpty {
                Text(voiceHandler.lastAnswer)
                    .font(.subheadline).italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            } else {
                Text("Hold button, ask a question, release for answer.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let err = voiceHandler.errorMessage {
                Text(err).font(.caption).foregroundStyle(.red)
            }

            Button(action: {}) {
                Label(voiceHandler.isListening ? "Recording…" : "Hold to Ask",
                      systemImage: voiceHandler.isListening ? "waveform" : "mic.circle.fill")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(voiceHandler.isListening ? Color.red.opacity(0.2) : Color.purple.opacity(0.12))
                    .foregroundStyle(voiceHandler.isListening ? .red : .purple)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .disabled(voiceHandler.isThinking)
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !voiceHandler.isListening { voiceHandler.startListening() }
                    }
                    .onEnded { _ in
                        if voiceHandler.isListening { onRelease() }
                    }
            )
        }
        .padding(14)
        .background(.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.purple.opacity(0.22), lineWidth: 1))
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - BLE Status Pill
// ─────────────────────────────────────────────────────────────────────────────

struct BLEStatusPill: View {
    let state: BLEConnectionState

    private var pillColor: Color {
        switch state {
        case .connected:             return .green
        case .scanning, .connecting: return .orange
        case .disconnected, .unavailable: return .gray
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: state.symbolName).font(.caption2.bold())
            Text(state.displayText).font(.caption.bold()).lineLimit(1)
        }
        .foregroundStyle(pillColor)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(pillColor.opacity(0.14), in: Capsule())
        .overlay(Capsule().stroke(pillColor.opacity(0.30), lineWidth: 0.5))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Metric Tile
// ─────────────────────────────────────────────────────────────────────────────

struct MetricTile: View {
    let icon: String; let label: String; let value: String
    let unit: String; let color: Color; let trend: Trend

    var body: some View {
        HStack(spacing: 0) {
            // Coloured left accent bar
            RoundedRectangle(cornerRadius: 2)
                .fill(color)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: icon)
                        .font(.caption)
                        .foregroundStyle(color)
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    trendIcon
                }
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .minimumScaleFactor(0.6).lineLimit(1)
                    if !unit.isEmpty {
                        Text(unit).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
            .padding(14)
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private var trendIcon: some View {
        switch trend {
        case .up:
            Image(systemName: "arrow.up.right").font(.caption2.bold()).foregroundStyle(.red)
        case .down:
            Image(systemName: "arrow.down.right").font(.caption2.bold()).foregroundStyle(.blue)
        case .stable:
            Image(systemName: "minus").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Preview
// ─────────────────────────────────────────────────────────────────────────────

#Preview("Run Dashboard") {
    let telemetry = TelemetryModel()
    let settings  = SettingsStore()
    let speech    = SpeechSynthesizer()
    let loop      = CoachingLoop(
        telemetryModel:    telemetry,
        llmClient:         LLMClient(config: .init(
            apiKey:  "preview",
            baseURL: URL(string: "https://api.anthropic.com/v1/messages")!,
            modelID: "claude-3-5-haiku-20241022"
        )),
        speechSynthesizer: speech,
        failSafeCoach:     FailSafeCoach(),
        settings:          settings
    )
    let location = LocationManager(telemetryModel: telemetry)

    Task { @MainActor in
        telemetry.startSession()
        telemetry.targetDistanceKm = 21.1
        for _ in 0..<10 { telemetry.updateHeartRate(Double.random(in: 148...162)) }
        for _ in 0..<10 { telemetry.addDistance(0.3) }
        telemetry.updateCadence(172)
        telemetry.updatePaceFromLocation(5.25)
        loop.lastCue = "Great pace — keep your cadence at 172 and stay relaxed."
    }

    return NavigationStack {
        RunDashboardView()
            .environmentObject(telemetry)
            .environmentObject(loop)
            .environmentObject(location)
            .environmentObject(BLEHeartRateManager(telemetryModel: telemetry))
            .environmentObject(RunHistoryStore())
            .environmentObject(speech)
    }
}
