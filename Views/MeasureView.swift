import SwiftUI
import ARKit

struct MeasureView: View {
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var controller = MeasureController()
    @State private var showHistory = false
    @State private var shareURL: URL?

    var body: some View {
        ZStack {
            if ARWorldTrackingConfiguration.isSupported {
                ARViewContainer(arView: controller.arView)
                    .ignoresSafeArea()
            } else {
                StudioTheme.bg.ignoresSafeArea()
                UnsupportedHardwareBanner(
                    title: "AR Tape Measure Needs Physical iPhone",
                    message: "On your iPhone 17 Pro, point the crosshair at any surface to measure Distance, Polygon Area, and Vertical Height with LiDAR accuracy."
                )
            }

            // Center Crosshair Reticle
            Circle()
                .stroke(controller.hasReticleHit ? StudioTheme.cyan : .white.opacity(0.4), lineWidth: 2)
                .frame(width: 24, height: 24)
            Circle()
                .fill(controller.hasReticleHit ? StudioTheme.cyan : .white)
                .frame(width: 5, height: 5)

            VStack {
                HStack {
                    Picker("Mode", selection: $controller.mode) {
                        ForEach(MeasurementEntry.Mode.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))

                    Button {
                        showHistory = true
                    } label: {
                        Image(systemName: "list.bullet.clipboard")
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .padding()

                // Live Readout Pill
                HStack(spacing: 12) {
                    if controller.mode == .area, let area = controller.liveAreaSqM {
                        MetricPill(title: "Area", value: settings.unit.formatArea(area), color: StudioTheme.amber)
                    }
                    if controller.mode == .height, let h = controller.liveHeightM {
                        MetricPill(title: "Height ΔY", value: settings.unit.formatLength(h), color: StudioTheme.emerald)
                    }
                    if let total = controller.livePerimeterM {
                        MetricPill(title: controller.mode == .area ? "Perimeter" : "Total", value: settings.unit.formatLength(total), color: StudioTheme.cyan)
                    }
                    if let live = controller.livePreviewDistance {
                        MetricPill(title: "Live", value: settings.unit.formatLength(live), color: .white)
                    }
                }

                Spacer()

                HStack(spacing: 22) {
                    Button {
                        controller.undoLast()
                        settings.impact(.light)
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .disabled(controller.currentPoints.isEmpty)

                    Button {
                        controller.addPointAtReticle()
                        settings.impact(.medium)
                    } label: {
                        ZStack {
                            Circle().fill(StudioTheme.cyan).frame(width: 72, height: 72)
                            Image(systemName: "plus")
                                .font(.title.weight(.bold))
                                .foregroundStyle(.black)
                        }
                    }

                    Button {
                        controller.commitMeasurement()
                        settings.impact(.heavy)
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(width: 52, height: 52)
                            .background(StudioTheme.emerald, in: Circle())
                    }
                    .disabled(controller.currentPoints.count < 2)
                    .opacity(controller.currentPoints.count < 2 ? 0.4 : 1)
                }
                .padding(.bottom, 22)
            }
        }
        .onAppear { controller.start() }
        .onDisappear { controller.pause() }
        .sheet(isPresented: $showHistory) {
            NavigationStack {
                List {
                    if controller.savedEntries.isEmpty {
                        ContentUnavailableView("No Saved Measurements", systemImage: "ruler", description: Text("Tap + to place LiDAR points, then tap ✓ to log a measurement."))
                    } else {
                        ForEach(controller.savedEntries) { e in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(e.mode.rawValue).font(.headline)
                                    Text("\(e.pointCount) points • \(e.timestamp.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing) {
                                    Text(e.mode == .area
                                         ? settings.unit.formatArea(e.valueMetersOrSqM)
                                         : settings.unit.formatLength(e.valueMetersOrSqM))
                                        .font(.headline.monospacedDigit())
                                        .foregroundStyle(StudioTheme.cyan)
                                    if let p = e.perimeterMeters {
                                        Text("Perim: \(settings.unit.formatLength(p))")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .onDelete { controller.savedEntries.remove(atOffsets: $0) }
                    }
                }
                .navigationTitle("Measurements")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close") { showHistory = false }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        if let csv = controller.exportMeasurementsCSV(unit: settings.unit) {
                            ShareLink(item: csv) {
                                Label("CSV", systemImage: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
        }
    }
}
