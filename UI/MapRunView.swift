import SwiftUI
import MapKit
import CoreLocation

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - MapRunView
// ─────────────────────────────────────────────────────────────────────────────

/// Map view showing:
///   • Orange polyline  — reference course overlay (e.g. Brighton Half route)
///   • Blue polyline    — runner's live breadcrumb trail
///   • Green flag       — start of the runner's recorded route
///   • Runner icon      — current position
///
/// Can be presented as a full-screen sheet (`isSheet: true`, default) or
/// embedded directly as a `TabView` page (`isSheet: false`).
struct MapRunView: View {

    let coordinates:       [CLLocationCoordinate2D]
    let courseCoordinates: [CLLocationCoordinate2D]
    let isSheet:           Bool

    @Environment(\.dismiss) private var dismiss

    @State private var cameraPosition: MapCameraPosition

    // ── Init ──────────────────────────────────────────────────────────────────

    init(
        coordinates:       [CLLocationCoordinate2D],
        courseCoordinates: [CLLocationCoordinate2D] = [],
        isSheet:           Bool                     = true
    ) {
        self.coordinates       = coordinates
        self.courseCoordinates = courseCoordinates
        self.isSheet           = isSheet

        // Camera: prefer live position, fall back to course start, then auto
        let anchor = coordinates.last ?? courseCoordinates.first
        if let anchor {
            _cameraPosition = State(initialValue: .region(MKCoordinateRegion(
                center: anchor,
                latitudinalMeters: 800,
                longitudinalMeters: 800
            )))
        } else {
            _cameraPosition = State(initialValue: .automatic)
        }
    }

    // ── Body ──────────────────────────────────────────────────────────────────

    var body: some View {
        if isSheet {
            NavigationStack {
                mapContent
                    .navigationTitle("Route Map")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
            }
        } else {
            mapContent
        }
    }

    // ── Map content ───────────────────────────────────────────────────────────

    @ViewBuilder
    private var mapContent: some View {
        Group {
            if coordinates.isEmpty && courseCoordinates.isEmpty {
                ContentUnavailableView(
                    "No Route Yet",
                    systemImage: "map",
                    description: Text("GPS points appear here once the run is underway outdoors.")
                )
            } else {
                Map(position: $cameraPosition) {

                    // ── Orange course overlay ──────────────────────────────
                    if !courseCoordinates.isEmpty {
                        MapPolyline(coordinates: courseCoordinates)
                            .stroke(
                                .orange.opacity(0.75),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round,
                                                   lineJoin: .round, dash: [6, 4])
                            )
                    }

                    // ── Blue live runner trail ─────────────────────────────
                    if !coordinates.isEmpty {
                        MapPolyline(coordinates: coordinates)
                            .stroke(.blue, style: StrokeStyle(lineWidth: 4, lineCap: .round,
                                                              lineJoin: .round))
                    }

                    // ── Start marker ──────────────────────────────────────
                    if let start = coordinates.first {
                        Annotation("Start", coordinate: start, anchor: .bottom) {
                            Image(systemName: "flag.fill")
                                .foregroundStyle(.green)
                                .padding(6)
                                .background(.white, in: Circle())
                                .shadow(radius: 2)
                        }
                    }

                    // ── Current position marker ────────────────────────────
                    if let current = coordinates.last {
                        Annotation("You", coordinate: current, anchor: .bottom) {
                            Image(systemName: "figure.run")
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(.blue, in: Circle())
                                .shadow(radius: 3)
                        }
                    }

                    // ── Course start pin (when no live route yet) ──────────
                    if coordinates.isEmpty, let courseStart = courseCoordinates.first {
                        Annotation(BrightonHalfCourse.name, coordinate: courseStart, anchor: .bottom) {
                            Image(systemName: "mappin.circle.fill")
                                .foregroundStyle(.orange)
                                .font(.title2)
                                .shadow(radius: 2)
                        }
                    }
                }
                .mapStyle(.standard(elevation: .realistic))
                .mapControls {
                    MapCompass()
                    MapScaleView()
                    MapUserLocationButton()
                }
                // ── Re-centre button ──────────────────────────────────────
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        let anchor = coordinates.last ?? courseCoordinates.first
                        if let anchor {
                            withAnimation {
                                cameraPosition = .region(MKCoordinateRegion(
                                    center: anchor,
                                    latitudinalMeters: 800,
                                    longitudinalMeters: 800
                                ))
                            }
                        }
                    } label: {
                        Image(systemName: "location.fill")
                            .padding(12)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(16)
                }
                // ── Info badge ────────────────────────────────────────────
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        if !courseCoordinates.isEmpty {
                            Label(BrightonHalfCourse.name, systemImage: "map.circle.fill")
                                .font(.caption2.bold())
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        if coordinates.count > 1 {
                            Text("\(coordinates.count) GPS pts")
                                .font(.caption2.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    .padding(12)
                }
            }
        }
    }
}
