import SwiftUI

struct DepthInspectorView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var controller = DepthInspectorController()
    @State private var savedToast = false

    var body: some View {
        ZStack {
            StudioTheme.bg.ignoresSafeArea()

            if let img = controller.depthImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()
            } else if !controller.isSupported {
                UnsupportedHardwareBanner(
                    title: "Depth Map Needs LiDAR",
                    message: "On your iPhone 17 Pro, this mode renders a real-time Turbo LiDAR depth heatmap and confidence buffer with tap-free center distance readout."
                )
            }

            // Center Crosshair
            Image(systemName: "plus")
                .font(.title3.weight(.light))
                .foregroundStyle(.white)
                .shadow(color: .black, radius: 4)

            VStack {
                HStack {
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
                    Spacer()
                    HUDBadge(
                        icon: "waveform.path.ecg.rectangle",
                        text: controller.showConfidenceMap ? "Confidence Map" : "Depth: \(settings.unit.formatLength(controller.centerDistanceM))",
                        color: StudioTheme.coral
                    )
                }
                .padding()

                if !controller.showConfidenceMap && controller.isSupported {
                    HStack(spacing: 10) {
                        MetricPill(title: "Min", value: settings.unit.formatLength(controller.minDistanceM), color: StudioTheme.coral)
                        MetricPill(title: "Center", value: settings.unit.formatLength(controller.centerDistanceM), color: .white)
                        MetricPill(title: "Max", value: settings.unit.formatLength(controller.maxDistanceM), color: StudioTheme.cyan)
                        Spacer()
                    }
                    .padding(.horizontal)
                }

                Spacer()

                if savedToast {
                    Text("Saved Depth + RGB Pair to Photos")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(StudioTheme.emerald, in: Capsule())
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                VStack(spacing: 12) {
                    HStack {
                        Toggle("Confidence Overlay", isOn: $controller.showConfidenceMap)
                            .font(.caption.weight(.semibold))
                    }
                    if !controller.showConfidenceMap {
                        HStack {
                            Text("Range Scale: \(settings.unit.formatLength(controller.rangeCeilingMeters))")
                                .font(.caption2)
                            Slider(value: $controller.rangeCeilingMeters, in: 1.5...8.0)
                                .tint(StudioTheme.coral)
                        }
                    }

                    Button {
                        if controller.saveSnapshotToPhotos() {
                            settings.impact(.medium)
                            withAnimation { savedToast = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                withAnimation { savedToast = false }
                            }
                        }
                    } label: {
                        Label("Save Depth + RGB Snapshot", systemImage: "camera.shutter.button.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StudioTheme.cyan, in: Capsule())
                    }
                    .disabled(!controller.isSupported)
                }
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                .padding()
            }
        }
        .onAppear { if controller.isSupported { controller.start() } }
        .onDisappear { controller.pause() }
    }
}
