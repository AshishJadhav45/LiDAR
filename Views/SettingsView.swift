import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var store: ScanStore
    @State private var caps = DeviceCapabilities.detect()
    @State private var showConfirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section("iPhone LiDAR Diagnostics") {
                    capabilityRow("ARKit World Tracking", caps.supportsWorldTracking)
                    capabilityRow("LiDAR Scene Mesh", caps.supportsSceneReconstructionMesh)
                    capabilityRow("Semantic Classification", caps.supportsSceneReconstructionClassification)
                    capabilityRow("LiDAR Depth Map", caps.supportsSceneDepth)
                    capabilityRow("Smoothed Depth Fusion", caps.supportsSmoothedSceneDepth)
                    capabilityRow("Apple RoomPlan API", caps.supportsRoomPlan)
                }

                Section("Units & General") {
                    Picker("Measurement Units", selection: $settings.unitRaw) {
                        ForEach(MeasurementUnit.allCases) { u in
                            Text(u.label).tag(u.rawValue)
                        }
                    }
                    Toggle("Haptic Feedback", isOn: $settings.hapticsEnabled)
                }

                Section("Mesh & Point Cloud Defaults") {
                    VStack(alignment: .leading) {
                        Text("Max Scan Range: \(settings.unit.formatLength(settings.maxScanRangeMeters))")
                        Slider(value: $settings.maxScanRangeMeters, in: 1.5...8.0, step: 0.5)
                    }
                    VStack(alignment: .leading) {
                        Text("Point Cloud Voxel Detail: \(Int(settings.pointCloudVoxelMM)) mm")
                        Slider(value: $settings.pointCloudVoxelMM, in: 10...60, step: 5)
                    }
                    Stepper("Depth Sampling Stride: \(settings.pointCloudStride)px", value: $settings.pointCloudStride, in: 1...6)
                    Picker("Min LiDAR Confidence", selection: $settings.minConfidenceLevel) {
                        Text("Low (All)").tag(0)
                        Text("Medium+").tag(1)
                        Text("High Only").tag(2)
                    }
                    Toggle("Paint RGB Vertex Colors", isOn: $settings.captureVertexColors)
                }

                Section("Gaussian Splat / NeRF Dataset") {
                    VStack(alignment: .leading) {
                        Text(String(format: "Capture Interval: %.1f sec", settings.datasetCaptureInterval))
                        Slider(value: $settings.datasetCaptureInterval, in: 0.3...2.0, step: 0.1)
                    }
                }

                Section("Storage & Files App") {
                    HStack {
                        Text("Saved Scans")
                        Spacer()
                        Text("\(store.scans.count)").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Total Disk Usage")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: store.totalStorageBytes, countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                    Text("Scans are also directly accessible in the iPhone Files app under On My iPhone → LidarStudio.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Delete All Scans", role: .destructive) {
                        showConfirmDelete = true
                    }
                    .disabled(store.scans.isEmpty)
                }
            }
            .navigationTitle("Settings")
            .alert("Delete all saved scans?", isPresented: $showConfirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete All", role: .destructive) { store.deleteAll() }
            }
        }
    }

    private func capabilityRow(_ title: String, _ supported: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: supported ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(supported ? StudioTheme.emerald : StudioTheme.coral)
        }
    }
}
