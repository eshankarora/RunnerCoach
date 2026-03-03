import SwiftUI
import MapKit

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - RunDetailView
// ─────────────────────────────────────────────────────────────────────────────

/// Full detail for a completed run: stats grid, route map, and all coaching cues.
struct RunDetailView: View {

    let record: RunRecord

    /// Camera starts centred on the route's midpoint, or defaults to automatic.
    @State private var cameraPosition: MapCameraPosition

    init(record: RunRecord) {
        self.record = record
        if let mid = record.routeCoordinates.midpoint {
            _cameraPosition = State(initialValue: .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: mid.latitude, longitude: mid.longitude),
                latitudinalMeters: 1200,
                longitudinalMeters: 1200
            )))
        } else {
            _cameraPosition = State(initialValue: .automatic)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {

                // ── Hero header ────────────────────────────────────────────
                heroHeader

                // ── Stats grid ────────────────────────────────────────────
                statsGrid
                    .padding(.horizontal)

                // ── Route map (only when GPS data was saved) ──────────────
                if !record.routeCoordinates.isEmpty {
                    routeMapSection
                }

                // ── Coaching cues log ─────────────────────────────────────
                if !record.cues.isEmpty {
                    cueLogSection
                        .padding(.horizontal)
                }

                Spacer(minLength: 24)
            }
            .padding(.top, 12)
        }
        .navigationTitle(record.date.formatted(date: .abbreviated, time: .omitted))
        .navigationBarTitleDisplayMode(.inline)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Sections
    // ─────────────────────────────────────────────────────────────────────────

    private var heroHeader: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 48))
                .foregroundStyle(goalColor(record.goal))
            Text(record.goal.rawValue + " Run")
                .font(.title2.bold())
            Text(record.date.formatted(date: .complete, time: .shortened))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 8)
    }

    private var statsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
            DetailStatCell(icon: "map.fill",          color: .orange,
                           label: "Distance",         value: String(format: "%.2f km", record.totalDistanceKm))
            DetailStatCell(icon: "timer",             color: .purple,
                           label: "Duration",         value: formatDuration(record.durationSeconds))
            DetailStatCell(icon: "speedometer",       color: .blue,
                           label: "Avg Pace",         value: formatPace(record.avgPaceMinPerKm))
            DetailStatCell(icon: "heart.fill",        color: .red,
                           label: "Avg HR",           value: record.avgHeartRate > 0
                                                                  ? "\(Int(record.avgHeartRate)) bpm" : "—")
            DetailStatCell(icon: "heart.circle.fill", color: .pink,
                           label: "Peak HR",          value: record.maxHeartRate > 0
                                                                  ? "\(Int(record.maxHeartRate)) bpm" : "—")
            DetailStatCell(icon: "quote.bubble.fill", color: .teal,
                           label: "AI Cues",          value: "\(record.cues.count)")
        }
    }

    @ViewBuilder
    private var routeMapSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Route", systemImage: "map.fill")
                .font(.headline)
                .padding(.horizontal)

            let clCoords = record.routeCoordinates.map {
                CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
            }

            Map(position: $cameraPosition) {
                // Route polyline
                MapPolyline(coordinates: clCoords)
                    .stroke(.blue, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))

                // Start flag
                if let start = clCoords.first {
                    Annotation("Start", coordinate: start, anchor: .bottom) {
                        Image(systemName: "flag.fill")
                            .foregroundStyle(.green)
                            .padding(6)
                            .background(.white, in: Circle())
                            .shadow(radius: 2)
                    }
                }

                // Finish flag
                if let finish = clCoords.last, clCoords.count > 1 {
                    Annotation("Finish", coordinate: finish, anchor: .bottom) {
                        Image(systemName: "flag.checkered")
                            .foregroundStyle(.orange)
                            .padding(6)
                            .background(.white, in: Circle())
                            .shadow(radius: 2)
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .frame(height: 280)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal)
        }
    }

    private var cueLogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Coaching Cues (\(record.cues.count))", systemImage: "quote.bubble")
                .font(.headline)

            ForEach(Array(record.cues.enumerated()), id: \.offset) { idx, cue in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(idx + 1)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(.blue, in: Circle())
                    Text(cue)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 2)
                if idx < record.cues.count - 1 {
                    Divider()
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: Helpers
    // ─────────────────────────────────────────────────────────────────────────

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
        let h = Int(seconds) / 3600
        let m = (Int(seconds) % 3600) / 60
        let s = Int(seconds) % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%d:%02d", m, s)
    }

    private func formatPace(_ minPerKm: Double) -> String {
        guard minPerKm > 0, minPerKm.isFinite else { return "— /km" }
        let m = Int(minPerKm)
        let s = Int((minPerKm - Double(m)) * 60)
        return String(format: "%d:%02d /km", m, s)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Detail Stat Cell
// ─────────────────────────────────────────────────────────────────────────────

private struct DetailStatCell: View {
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
// MARK: - Array midpoint helper
// ─────────────────────────────────────────────────────────────────────────────

private extension Array where Element == RunCoordinate {
    /// Returns the coordinate at the midpoint of the array, for camera centring.
    var midpoint: RunCoordinate? {
        guard !isEmpty else { return nil }
        return self[count / 2]
    }
}
