import SwiftUI
import RealityKit
import QuickLook
import AVFoundation

@MainActor
final class ObjectCaptureCoordinator: ObservableObject {
    enum Phase: Equatable {
        case intro
        case capturing
        case processing(progress: Double, status: String)
        case finished(usdzURL: URL)
        case failed(message: String)
    }

    @Published var phase: Phase = .intro
    @Published var session: ObjectCaptureSession?
    @Published var isSupported: Bool = false
    @Published var shotCount: Int = 0
    @Published var statusHint: String = "Position the object inside the box"
    @Published var overCaptureEnabled: Bool = true
    @Published var highDetailFeatures: Bool = true

    private var imagesDir: URL?
    private var checkpointsDir: URL?
    private var stateTask: Task<Void, Never>?
    private var photogrammetrySession: PhotogrammetrySession?

    init() {
        #if !targetEnvironment(simulator)
        isSupported = ObjectCaptureSession.isSupported && PhotogrammetrySession.isSupported
        #else
        isSupported = false
        #endif
    }

    func startCapture() {
        guard isSupported else {
            phase = .failed(message: "Live 3D Object Capture requires a LiDAR-equipped iPhone Pro (iPhone 12 Pro – iPhone 17 Pro).")
            return
        }

        // Explicitly check/request camera permission BEFORE creating ObjectCaptureSession
        // (avoids SIGABRT / __pthread_kill on first launch on device)
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            launchObjectCaptureSession()
        case .notDetermined:
            Task { [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self else { return }
                if granted {
                    self.launchObjectCaptureSession()
                } else {
                    self.phase = .failed(message: "Camera permission is required. Enable it in Settings → LidarStudio → Camera.")
                }
            }
        case .denied, .restricted:
            phase = .failed(message: "Camera access is disabled. Please enable it in Settings → LidarStudio → Camera.")
        @unknown default:
            phase = .failed(message: "Camera permission unavailable.")
        }
    }

    private func launchObjectCaptureSession() {
        // Cancel any previous session cleanly before starting a new one
        stateTask?.cancel()
        stateTask = nil
        session?.cancel()
        session = nil

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let root = docs.appendingPathComponent("ObjectCapture_\(UUID().uuidString)", isDirectory: true)
        let imgs = root.appendingPathComponent("Images", isDirectory: true)
        let ckpts = root.appendingPathComponent("Checkpoints", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: imgs, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: ckpts, withIntermediateDirectories: true)
        } catch {
            phase = .failed(message: "Could not create capture folder: \(error.localizedDescription)")
            return
        }

        imagesDir = imgs
        checkpointsDir = ckpts

        let newSession = ObjectCaptureSession()
        var config = ObjectCaptureSession.Configuration()
        config.checkpointDirectory = ckpts
        config.isOverCaptureEnabled = overCaptureEnabled

        session = newSession
        phase = .capturing
        statusHint = "Center the object and tap Detect Object"

        // Observe state updates and start on the next main runloop tick after the view mounts
        observe(session: newSession)
        newSession.start(imagesDirectory: imgs, configuration: config)
    }

    func advanceSession() {
        guard let session else { return }
        switch session.state {
        case .ready:
            let started = session.startDetecting()
            if started {
                statusHint = "Adjust the box around your object, then start capture"
            }
        case .detecting:
            session.startCapturing()
            statusHint = "Walk slowly in a full circle around the object"
        case .capturing:
            session.finish()
        default:
            break
        }
    }

    func finishEarly() {
        session?.finish()
    }

    func cancelAndReset() {
        stateTask?.cancel()
        stateTask = nil
        photogrammetrySession?.cancel()
        photogrammetrySession = nil
        session?.cancel()
        session = nil
        shotCount = 0
        phase = .intro
    }

    private func observe(session: ObjectCaptureSession) {
        stateTask?.cancel()
        stateTask = Task { [weak self] in
            for await state in session.stateUpdates {
                guard let self else { return }
                await MainActor.run {
                    switch state {
                    case .ready:
                        self.statusHint = "Point at your object and tap Detect Object"
                    case .detecting:
                        self.statusHint = "Resize the 3D box tightly around the object"
                    case .capturing:
                        self.statusHint = "Slowly orbit 360° around the object"
                    case .finishing:
                        self.statusHint = "Finalizing captured photos..."
                    case .completed:
                        self.beginReconstruction()
                    case .failed(let err):
                        self.phase = .failed(message: "Capture error: \(err.localizedDescription)")
                    default:
                        break
                    }
                }
            }
        }
    }

    func updateShotCount() {
        if let s = session {
            shotCount = s.numberOfShotsTaken
        }
    }

    private func beginReconstruction() {
        guard let imgs = imagesDir else {
            phase = .failed(message: "No captured images found.")
            return
        }
        stateTask?.cancel()
        session = nil

        let ckpts = checkpointsDir
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let outURL = docs.appendingPathComponent("Object_\(UUID().uuidString).usdz")

        phase = .processing(progress: 0.02, status: "Starting on-device 3D reconstruction...")

        Task { [weak self, highDetailFeatures] in
            // Allow ObjectCaptureSession to fully release the camera & checkpoint lock
            try? await Task.sleep(nanoseconds: 500_000_000)
            do {
                var pgConfig = PhotogrammetrySession.Configuration()
                pgConfig.sampleOrdering = .sequential
                pgConfig.featureSensitivity = highDetailFeatures ? .high : .normal
                if let ckpts, FileManager.default.fileExists(atPath: ckpts.path) {
                    pgConfig.checkpointDirectory = ckpts
                }
                let pg = try PhotogrammetrySession(input: imgs, configuration: pgConfig)
                self?.photogrammetrySession = pg

                try pg.process(requests: [
                    .modelFile(url: outURL, detail: .reduced)
                ])

                for try await output in pg.outputs {
                    guard let self else { return }
                    switch output {
                    case .requestProgress(_, let fraction):
                        self.phase = .processing(
                            progress: fraction,
                            status: "Building textured 3D mesh... \(Int((fraction * 100).rounded()))%"
                        )
                    case .requestComplete(_, let result):
                        if case .modelFile(let url) = result {
                            self.phase = .finished(usdzURL: url)
                        }
                    case .requestError(_, let err):
                        self.phase = .failed(message: "3D processing error: \(err.localizedDescription)")
                    case .processingCancelled:
                        self.phase = .intro
                    default:
                        break
                    }
                }
            } catch {
                self?.phase = .failed(message: "Could not build 3D object: \(error.localizedDescription)")
            }
        }
    }
}

struct ObjectCaptureScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ScanStore
    @EnvironmentObject private var settings: AppSettings

    @StateObject private var coordinator = ObjectCaptureCoordinator()
    @State private var showSavePrompt = false
    @State private var showQuickLook = false
    @State private var objectName = ""
    @State private var finishedURL: URL?

    var body: some View {
        ZStack {
            StudioTheme.bg.ignoresSafeArea()

            switch coordinator.phase {
            case .intro:
                introView

            case .capturing:
                if let session = coordinator.session {
                    ObjectCaptureView(session: session)
                        .ignoresSafeArea()

                    captureOverlay(session: session)
                }

            case .processing(let progress, let status):
                processingView(progress: progress, status: status)

            case .finished(let url):
                finishedView(url: url)

            case .failed(let message):
                errorView(message: message)
            }
        }
        .onDisappear {
            if case .processing = coordinator.phase { return }
            coordinator.cancelAndReset()
        }
        .sheet(isPresented: $showQuickLook) {
            if let url = finishedURL {
                QuickLookPreview(url: url)
            }
        }
        .alert("Save 3D Object", isPresented: $showSavePrompt) {
            TextField("Object Name", text: $objectName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let url = finishedURL {
                    _ = try? store.saveObjectScan(name: objectName, usdzSourceURL: url)
                    settings.impact(.heavy)
                    dismiss()
                }
            }
        }
    }

    private var introView: some View {
        VStack(spacing: 22) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.ultraThinMaterial, in: Circle())
                }
                Spacer()
                HUDBadge(icon: "cube.fill", text: "Object Capture", color: StudioTheme.pink)
            }
            .padding()

            Spacer()

            Image(systemName: "cube.transparent.fill")
                .font(.system(size: 74))
                .foregroundStyle(StudioTheme.pink)
                .shadow(color: StudioTheme.pink.opacity(0.4), radius: 20)

            Text("Live 3D Object Capture")
                .font(.title.weight(.bold))
                .foregroundStyle(.white)

            Text("Walk slowly around any physical object to automatically detect it, capture overlapping angles with LiDAR, and build a photorealistic textured USDZ model right on your iPhone 17 Pro.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            // Quality toggles
            VStack(spacing: 10) {
                Toggle("High Detail Feature Matching", isOn: $coordinator.highDetailFeatures)
                    .font(.caption.weight(.semibold))
                Divider().overlay(Color.white.opacity(0.08))
                Toggle("Over-Capture (Better Bottom & Sides)", isOn: $coordinator.overCaptureEnabled)
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StudioTheme.cardStroke, lineWidth: 1))
            .padding(.horizontal, 24)

            // Tips
            VStack(alignment: .leading, spacing: 8) {
                tipRow("sun.max.fill", "Use bright, even lighting (avoid harsh shadows)")
                tipRow("arrow.triangle.2.circlepath", "Keep the object still and walk slowly 360°")
                tipRow("sparkles", "Works best on matte, textured objects")
            }
            .padding()
            .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StudioTheme.cardStroke, lineWidth: 1))
            .padding(.horizontal, 24)

            Spacer()

            Button {
                settings.impact(.medium)
                coordinator.startCapture()
            } label: {
                Label("Start Live Object Scan", systemImage: "camera.viewfinder")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(StudioTheme.pink, in: Capsule())
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 28)
        }
    }

    private func captureOverlay(session: ObjectCaptureSession) -> some View {
        VStack {
            HStack {
                Button {
                    coordinator.cancelAndReset()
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
                    icon: "photo.stack.fill",
                    text: "\(session.numberOfShotsTaken) shots",
                    color: StudioTheme.pink
                )
            }
            .padding()

            Text(coordinator.statusHint)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.6), in: Capsule())

            Spacer()

            HStack(spacing: 14) {
                if case .ready = session.state {
                    actionButton(title: "Detect Object", icon: "viewfinder", color: StudioTheme.pink) {
                        coordinator.advanceSession()
                    }
                } else if case .detecting = session.state {
                    actionButton(title: "Start Capturing", icon: "record.circle", color: StudioTheme.emerald) {
                        coordinator.advanceSession()
                    }
                } else if case .capturing = session.state {
                    actionButton(title: "Finish & Build 3D", icon: "checkmark.circle.fill", color: StudioTheme.cyan) {
                        coordinator.finishEarly()
                    }
                }
            }
            .padding(.bottom, 30)
        }
    }

    private func processingView(progress: Double, status: String) -> some View {
        VStack(spacing: 22) {
            Spacer()
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.12), lineWidth: 10)
                    .frame(width: 120, height: 120)
                Circle()
                    .trim(from: 0, to: max(0.03, progress))
                    .stroke(StudioTheme.pink, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .frame(width: 120, height: 120)
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.25), value: progress)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.title2.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
            }
            Text("Building Live 3D Object")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
            Text(status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text("Keep the app open while your iPhone finishes photogrammetry on-device.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Spacer()
            Button("Cancel", role: .destructive) {
                coordinator.cancelAndReset()
            }
            .padding(.bottom, 30)
        }
    }

    private func finishedView(url: URL) -> some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 72))
                .foregroundStyle(StudioTheme.emerald)
            Text("3D Object Ready!")
                .font(.title.weight(.bold))
                .foregroundStyle(.white)
            Text("Your photorealistic textured USDZ model was reconstructed completely on-device.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            VStack(spacing: 12) {
                Button {
                    finishedURL = url
                    showQuickLook = true
                } label: {
                    Label("Preview in 3D / AR", systemImage: "arkit")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StudioTheme.card, in: Capsule())
                        .overlay(Capsule().stroke(StudioTheme.cyan.opacity(0.6), lineWidth: 1))
                }

                Button {
                    finishedURL = url
                    objectName = "3D Object \(store.scans.count + 1)"
                    showSavePrompt = true
                } label: {
                    Label("Save to Library", systemImage: "square.and.arrow.down.fill")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StudioTheme.emerald, in: Capsule())
                }

                ShareLink(item: url) {
                    Label("Share USDZ File", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StudioTheme.cyan)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 28)
            Spacer()
        }
    }

    private func errorView(message: String) -> some View {
        VStack(spacing: 18) {
            Spacer()
            UnsupportedHardwareBanner(
                title: "Object Capture Unavailable",
                message: message
            )
            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
            Spacer()
        }
    }

    private func actionButton(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button {
            settings.impact(.medium)
            action()
        } label: {
            Label(title, systemImage: icon)
                .font(.headline.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                .background(color, in: Capsule())
        }
    }

    private func tipRow(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(StudioTheme.pink)
                .frame(width: 22)
            Text(text)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
            Spacer()
        }
    }
}
