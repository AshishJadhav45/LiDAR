import SwiftUI

struct PointCloudScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ScanStore
    @EnvironmentObject private var settings: AppSettings

    @StateObject private var controller = PointCloudScannerController()
    @State private var showSavePrompt = false
    @State private var scanName = ""
    @State private var isSaving = false
    @State private var showMetalPreview = false
    @State private var voxelMM: Double = 25
    @State private var maxRange: Double = 4.5
    @State private var minConf: Int = 1

    var body: some View {
        ZStack {
            if controller.isSupported {
                if showMetalPreview {
                    MetalPointCloudView(points: controller.previewPoints, pointSize: 16.0)
                        .ignoresSafeArea()
                } else {
                    ARViewContainer(arView: controller.arView)
                        .ignoresSafeArea()
                }
            } else {
                StudioTheme.bg.ignoresSafeArea()
                UnsupportedHardwareBanner(
                    title: "LiDAR Point Cloud Needs iPhone Pro",
                    message: "Install on your iPhone 17 Pro to stream real-time depth points into the Metal GPU renderer and export colored PLY/XYZ files."
                )
            }

            VStack {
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

                    HUDBadge(icon: "circle.grid.3x3.fill", text: controller.trackingQuality, color: StudioTheme.emerald)
                    Spacer()

                    Button {
                        showMetalPreview.toggle()
                    } label: {
                        Label(showMetalPreview ? "Camera" : "3D Preview", systemImage: showMetalPreview ? "camera.fill" : "cube.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)

                HStack(spacing: 8) {
                    MetricPill(title: "Points", value: "\(controller.pointCount)", color: StudioTheme.emerald)
                    MetricPill(title: "Voxel", value: "\(Int(voxelMM)) mm", color: StudioTheme.cyan)
                    MetricPill(title: "Range", value: settings.unit.formatLength(maxRange), color: StudioTheme.amber)
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 4)

                Spacer()

                // Compact tuning bar
                VStack(spacing: 8) {
                    HStack {
                        Text("Voxel Detail: \(Int(voxelMM)) mm")
                            .font(.caption2.weight(.semibold))
                        Spacer()
                        Picker("Confidence", selection: $minConf) {
                            Text("All").tag(0)
                            Text("Med+").tag(1)
                            Text("High").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 170)
                    }
                    Slider(value: $voxelMM, in: 10...60, step: 5)
                        .tint(StudioTheme.emerald)
                        .onChange(of: voxelMM) { _, _ in applyConfig() }
                        .onChange(of: minConf) { _, _ in applyConfig() }
                }
                .padding(12)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal)

                HStack(spacing: 20) {
                    Button {
                        controller.clear()
                        settings.impact(.light)
                    } label: {
                        Image(systemName: "trash")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(.ultraThinMaterial, in: Circle())
                    }

                    Button {
                        if controller.isScanning {
                            controller.pause()
                        } else {
                            applyConfig()
                            controller.start(reset: false)
                        }
                        settings.impact(.medium)
                    } label: {
                        ZStack {
                            Circle().stroke(.white, lineWidth: 3).frame(width: 72, height: 72)
                            RoundedRectangle(cornerRadius: controller.isScanning ? 8 : 30)
                                .fill(StudioTheme.emerald)
                                .frame(width: controller.isScanning ? 30 : 58, height: controller.isScanning ? 30 : 58)
                        }
                    }
                    .disabled(!controller.isSupported)

                    Button {
                        controller.pause()
                        scanName = "Point Cloud \(store.scans.count + 1)"
                        showSavePrompt = true
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(width: 52, height: 52)
                            .background(StudioTheme.cyan, in: Circle())
                    }
                    .disabled(controller.pointCount == 0)
                    .opacity(controller.pointCount == 0 ? 0.4 : 1)
                }
                .padding(.vertical, 20)
            }

            if isSaving {
                Color.black.opacity(0.6).ignoresSafeArea()
                ProgressView("Writing PLY Point Cloud...")
                    .padding(24)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .onAppear {
            voxelMM = settings.pointCloudVoxelMM
            maxRange = settings.maxScanRangeMeters
            minConf = settings.minConfidenceLevel
            applyConfig()
            if controller.isSupported { controller.start(reset: true) }
        }
        .onDisappear { controller.pause() }
        .alert("Save Point Cloud", isPresented: $showSavePrompt) {
            TextField("Scan Name", text: $scanName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                isSaving = true
                let cloud = controller.snapshotPointCloud()
                Task {
                    _ = try? await store.savePointCloudScan(name: scanName, cloud: cloud)
                    settings.impact(.heavy)
                    isSaving = false
                    dismiss()
                }
            }
        }
    }

    private func applyConfig() {
        controller.configure(voxelMM: voxelMM, stride: settings.pointCloudStride, maxRange: maxRange, minConfidence: minConf)
    }
}
