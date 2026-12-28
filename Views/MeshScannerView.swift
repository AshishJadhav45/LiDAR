import SwiftUI
import RealityKit

struct ARViewContainer: UIViewRepresentable {
    let arView: ARView
    func makeUIView(context: Context) -> ARView { arView }
    func updateUIView(_ uiView: ARView, context: Context) {}
}

struct MeshScannerView: View {
    let datasetMode: Bool

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ScanStore
    @EnvironmentObject private var settings: AppSettings

    @StateObject private var controller = MeshScannerController()
    @State private var showOverlay = true
    @State private var showSavePrompt = false
    @State private var isSaving = false
    @State private var scanName = ""
    @State private var showControls = false
    @State private var rangeLimit: Double = 5.0
    @State private var exportClassifiedColors = false

    var body: some View {
        ZStack {
            if controller.isSupported {
                ARViewContainer(arView: controller.arView)
                    .ignoresSafeArea()
            } else {
                StudioTheme.bg.ignoresSafeArea()
                UnsupportedHardwareBanner(
                    title: "LiDAR Mesh Scanner Needs iPhone Pro",
                    message: "Deploy this Xcode project to your iPhone 17 Pro to run real-time ARKit LiDAR mesh reconstruction. You can still load Sample Scans on the Scan Hub to test viewing and export."
                )
            }

            VStack {
                // Top Bar
                HStack(spacing: 8) {
                    Button {
                        controller.pause()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    HUDBadge(
                        icon: datasetMode ? "camera.metering.matrix" : "cube.transparent",
                        text: controller.trackingQuality,
                        color: datasetMode ? StudioTheme.violet : StudioTheme.cyan
                    )

                    Spacer()

                    if !datasetMode {
                        Button {
                            showOverlay.toggle()
                            controller.configure(
                                maxRange: rangeLimit,
                                captureColors: settings.captureVertexColors,
                                showOverlay: showOverlay,
                                datasetMode: false,
                                datasetInterval: settings.datasetCaptureInterval
                            )
                        } label: {
                            Image(systemName: showOverlay ? "eye.fill" : "eye.slash")
                                .foregroundStyle(.white)
                                .padding(10)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                    }

                    Button { showControls.toggle() } label: {
                        Image(systemName: "slider.horizontal.3")
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)

                if controller.thermalWarning {
                    HUDBadge(icon: "thermometer.high", text: "Device warm — pause if needed", color: StudioTheme.coral)
                }

                // Live Stats
                HStack(spacing: 8) {
                    if datasetMode {
                        MetricPill(title: "Frames", value: "\(controller.datasetFrameCount)", color: StudioTheme.violet)
                        MetricPill(title: "Interval", value: String(format: "%.1fs", settings.datasetCaptureInterval), color: StudioTheme.cyan)
                    } else {
                        MetricPill(title: "Vertices", value: formatCount(controller.vertexCount))
                        MetricPill(title: "Triangles", value: formatCount(controller.triangleCount), color: StudioTheme.emerald)
                        MetricPill(title: "Color", value: "\(controller.colorCoveragePercent)%", color: StudioTheme.amber)
                    }
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 4)

                Spacer()

                if showControls {
                    VStack(spacing: 12) {
                        HStack {
                            Text("Range Limit: \(settings.unit.formatLength(rangeLimit))")
                                .font(.caption.weight(.semibold))
                            Spacer()
                        }
                        Slider(value: $rangeLimit, in: 1.0...8.0, step: 0.5)
                            .tint(StudioTheme.cyan)

                        if !datasetMode {
                            Toggle("Export Classification Colors", isOn: $exportClassifiedColors)
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .padding()
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal)
                }

                // Bottom Action Bar
                HStack(spacing: 20) {
                    Button {
                        controller.reset()
                        settings.impact(.light)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    Button {
                        if controller.isScanning {
                            controller.pause()
                        } else {
                            controller.configure(
                                maxRange: rangeLimit,
                                captureColors: settings.captureVertexColors,
                                showOverlay: showOverlay,
                                datasetMode: datasetMode,
                                datasetInterval: settings.datasetCaptureInterval
                            )
                            controller.start(reset: false)
                        }
                        settings.impact(.medium)
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(.white, lineWidth: 3)
                                .frame(width: 72, height: 72)
                            RoundedRectangle(cornerRadius: controller.isScanning ? 8 : 30)
                                .fill(datasetMode ? StudioTheme.violet : StudioTheme.cyan)
                                .frame(width: controller.isScanning ? 30 : 58, height: controller.isScanning ? 30 : 58)
                        }
                    }
                    .disabled(!controller.isSupported)

                    Button {
                        controller.pause()
                        scanName = datasetMode
                            ? "Splat Dataset \(store.scans.count + 1)"
                            : "LiDAR Mesh \(store.scans.count + 1)"
                        showSavePrompt = true
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(width: 52, height: 52)
                            .background(StudioTheme.emerald, in: Circle())
                    }
                    .disabled(datasetMode ? controller.datasetFrameCount == 0 : controller.vertexCount == 0)
                    .opacity((datasetMode ? controller.datasetFrameCount == 0 : controller.vertexCount == 0) ? 0.4 : 1.0)
                }
                .padding(.bottom, 26)
                .padding(.top, 12)
            }

            if isSaving {
                Color.black.opacity(0.6).ignoresSafeArea()
                ProgressView("Saving & Exporting...")
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .onAppear {
            rangeLimit = settings.maxScanRangeMeters
            exportClassifiedColors = false
            controller.configure(
                maxRange: rangeLimit,
                captureColors: settings.captureVertexColors,
                showOverlay: showOverlay,
                datasetMode: datasetMode,
                datasetInterval: settings.datasetCaptureInterval
            )
            if controller.isSupported {
                controller.start(reset: true)
            }
        }
        .onDisappear { controller.pause() }
        .alert("Save Scan", isPresented: $showSavePrompt) {
            TextField("Scan Name", text: $scanName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { saveScan() }
        }
    }

    private func saveScan() {
        isSaving = true
        Task {
            if datasetMode {
                if let res = controller.finalizeDatasetDirectory() {
                    _ = try? store.saveDatasetScan(name: scanName, sourceDir: res.url, frameCount: res.frameCount)
                }
            } else {
                let mesh = controller.buildSnapshotMesh(useClassificationColors: exportClassifiedColors)
                _ = try? await store.saveMeshScan(name: scanName, mesh: mesh)
            }
            settings.impact(.heavy)
            isSaving = false
            dismiss()
        }
    }

    private func formatCount(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1_000) }
        return "\(n)"
    }
}
