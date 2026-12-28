import SwiftUI

struct ScanHubView: View {
    @EnvironmentObject private var store: ScanStore
    @EnvironmentObject private var settings: AppSettings

    enum ActiveScanner: Identifiable {
        case objectCapture
        case mesh
        case pointCloud
        case roomPlan
        case depth
        case dataset

        var id: String { "\(self)" }
    }

    @State private var activeScanner: ActiveScanner?
    @State private var caps = DeviceCapabilities.detect()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Header Hero
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("LIDAR STUDIO PRO")
                                .font(.caption.weight(.heavy))
                                .tracking(2)
                                .foregroundStyle(StudioTheme.cyan)
                            Text("Capture Anything\nin True 3D")
                                .font(.largeTitle.weight(.bold))
                                .foregroundStyle(.white)
                            Text(caps.supportsSceneReconstructionMesh
                                 ? "iPhone LiDAR Ready • All Pro Exports Unlocked"
                                 : "Simulator / Non-LiDAR Mode • Demo Scans Available")
                                .font(.caption)
                                .foregroundStyle(caps.supportsSceneReconstructionMesh ? StudioTheme.emerald : StudioTheme.amber)
                        }
                        Spacer()
                        Image(systemName: "sensor.tag.radiowaves.forward.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(StudioTheme.cyan)
                            .padding(12)
                            .background(StudioTheme.cyan.opacity(0.14), in: Circle())
                    }
                    .padding(.top, 8)

                    // Scanner Modes
                    VStack(spacing: 12) {
                        ScannerModeCard(
                            title: "Live 3D Object Capture",
                            subtitle: "Walk 360° around any real object to create a photorealistic textured 3D USDZ model on-device.",
                            badges: ["NEW", "Object Capture", "Textured USDZ"],
                            icon: "cube.fill",
                            color: StudioTheme.pink
                        ) {
                            settings.impact(.medium)
                            activeScanner = .objectCapture
                        }

                        ScannerModeCard(
                            title: "3D Mesh Scanner",
                            subtitle: "Real-time LiDAR mesh reconstruction with semantic classification & RGB vertex coloring.",
                            badges: ["USDZ", "OBJ", "PLY", "STL"],
                            icon: "cube.transparent",
                            color: StudioTheme.cyan
                        ) {
                            settings.impact(.medium)
                            activeScanner = .mesh
                        }

                        ScannerModeCard(
                            title: "Point Cloud Scanner",
                            subtitle: "High-density colored LiDAR point cloud with voxel deduplication & Metal 120 FPS viewer.",
                            badges: ["PLY", "XYZ", "Confidence"],
                            icon: "circle.grid.3x3.fill",
                            color: StudioTheme.emerald
                        ) {
                            settings.impact(.medium)
                            activeScanner = .pointCloud
                        }

                        ScannerModeCard(
                            title: "RoomPlan Floor Plan",
                            subtitle: "Automatic walls, doors, windows & furniture with multi-room stitching & CAD blueprints.",
                            badges: ["DXF", "PDF", "USDZ", "JSON"],
                            icon: "square.split.bottomrightquarter",
                            color: StudioTheme.amber
                        ) {
                            settings.impact(.medium)
                            activeScanner = .roomPlan
                        }

                        ScannerModeCard(
                            title: "Gaussian Splat / NeRF Capture",
                            subtitle: "Captures synced RGB keyframes + camera poses + intrinsics (transforms.json) for training.",
                            badges: ["Postshot", "Nerfstudio", "Luma"],
                            icon: "camera.metering.matrix",
                            color: StudioTheme.violet
                        ) {
                            settings.impact(.medium)
                            activeScanner = .dataset
                        }

                        ScannerModeCard(
                            title: "Live LiDAR Depth Inspector",
                            subtitle: "Real-time Turbo depth heatmap, confidence overlay, live range readout & snapshot export.",
                            badges: ["Depth Map", "Confidence", "Photos"],
                            icon: "waveform.path.ecg.rectangle",
                            color: StudioTheme.coral
                        ) {
                            settings.impact(.medium)
                            activeScanner = .depth
                        }
                    }

                    // Quick Test Samples button if library is empty
                    if store.scans.isEmpty {
                        Button {
                            Task {
                                await store.createDemoScans()
                                settings.impact(.medium)
                            }
                        } label: {
                            HStack {
                                Image(systemName: "wand.and.stars")
                                Text("Load 3 Sample Scans to Test Viewer & Exporters")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .foregroundStyle(.black)
                            .padding()
                            .background(StudioTheme.cyan, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }

                    // Recent stats strip
                    HStack(spacing: 12) {
                        StatTile(label: "Saved Scans", value: "\(store.scans.count)", icon: "tray.full.fill")
                        StatTile(
                            label: "Storage Used",
                            value: ByteCountFormatter.string(fromByteCount: store.totalStorageBytes, countStyle: .file),
                            icon: "internaldrive.fill"
                        )
                    }
                }
                .padding()
            }
            .background(StudioTheme.bg)
            .navigationBarHidden(true)
            .fullScreenCover(item: $activeScanner) { mode in
                switch mode {
                case .objectCapture:
                    ObjectCaptureScannerView()
                case .mesh:
                    MeshScannerView(datasetMode: false)
                case .dataset:
                    MeshScannerView(datasetMode: true)
                case .pointCloud:
                    PointCloudScannerView()
                case .roomPlan:
                    RoomPlanScannerView()
                case .depth:
                    DepthInspectorView()
                }
            }
        }
    }
}

private struct ScannerModeCard: View {
    let title: String
    let subtitle: String
    let badges: [String]
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 48, height: 48)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(color)
                    }
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        ForEach(badges, id: \.self) { badge in
                            Text(badge)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(color)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(color.opacity(0.14), in: Capsule())
                        }
                    }
                }
            }
            .padding(14)
            .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StudioTheme.cardStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct StatTile: View {
    let label: String
    let value: String
    let icon: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(StudioTheme.cyan)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
            }
            Spacer()
        }
        .padding(12)
        .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.cardStroke, lineWidth: 1))
    }
}
