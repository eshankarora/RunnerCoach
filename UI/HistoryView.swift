import SwiftUI

/// Displays a list of completed run sessions with swipe-to-delete.
struct HistoryView: View {

    @EnvironmentObject var history: RunHistoryStore

    var body: some View {
        Group {
            if history.records.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(history.records) { record in
                        NavigationLink(destination: RunDetailView(record: record)) {
                            RunRecordRow(record: record)
                        }
                    }
                    .onDelete(perform: history.delete)
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle("Past Runs")
        .toolbar {
            if !history.records.isEmpty {
                EditButton()
            }
        }
    }

    // ── Empty state ───────────────────────────────────────────────────────────

    private var emptyState: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "figure.run")
                .font(.system(size: 64))
                .foregroundStyle(.secondary)
            Text("No runs yet")
                .font(.title3.bold())
            Text("Complete your first run and it'll appear here.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Run Record Row
// ─────────────────────────────────────────────────────────────────────────────

struct RunRecordRow: View {
    let record: RunRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {

            // ── Date + goal chip ──────────────────────────────────────────
            HStack {
                Text(record.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline.bold())
                Spacer()
                Text(record.goal.rawValue)
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(goalColor(record.goal).opacity(0.15))
                    .foregroundStyle(goalColor(record.goal))
                    .clipShape(Capsule())
            }

            // ── Key stats ─────────────────────────────────────────────────
            HStack(spacing: 0) {
                HistoryMiniStat(label: "Distance",
                                value: String(format: "%.2f km", record.totalDistanceKm))
                Divider().frame(height: 30)
                HistoryMiniStat(label: "Time",
                                value: formatDuration(record.durationSeconds))
                Divider().frame(height: 30)
                HistoryMiniStat(label: "Avg Pace",
                                value: record.avgPaceMinPerKm > 0
                                           ? formatPace(record.avgPaceMinPerKm)
                                           : "—")
                Divider().frame(height: 30)
                HistoryMiniStat(label: "Avg HR",
                                value: record.avgHeartRate > 0
                                           ? String(format: "%.0f bpm", record.avgHeartRate)
                                           : "—")
            }
            .frame(maxWidth: .infinity)

            // ── Coach cues count ─────────────────────────────────────────
            if !record.cues.isEmpty {
                Label("\(record.cues.count) coaching cue\(record.cues.count == 1 ? "" : "s") delivered",
                      systemImage: "waveform")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    private func goalColor(_ goal: RunGoal) -> Color {
        switch goal {
        case .endurance: return .blue
        case .tempo:     return .orange
        case .intervals: return .red
        case .recovery:  return .green
        case .longRun:   return .purple
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    private func formatPace(_ minPerKm: Double) -> String {
        guard minPerKm > 0, minPerKm.isFinite else { return "—" }
        let m = Int(minPerKm)
        let s = Int((minPerKm - Double(m)) * 60)
        return String(format: "%d:%02d /km", m, s)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Mini Stat Cell (History-specific, avoids naming clash)
// ─────────────────────────────────────────────────────────────────────────────

struct HistoryMiniStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.footnote.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
