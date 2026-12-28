import Foundation
import ARKit
import RealityKit
import Combine
import UIKit
import CoreImage
import simd

@MainActor
final class MeshScannerController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isScanning: Bool = false
    @Published var isSupported: Bool = false
    @Published var anchorCount: Int = 0
    @Published var vertexCount: Int = 0
    @Published var triangleCount: Int = 0
    @Published var datasetFrameCount: Int = 0
    @Published var thermalWarning: Bool = false
    @Published var statusText: String = "Ready to scan"
    @Published var trackingQuality: String = "Initializing"
    @Published var colorCoveragePercent: Int = 0

    let arView = ARView(frame: .zero)

    private var meshAnchors: [UUID: ARMeshAnchor] = [:]
    private var vertexColorCache: [UUID: [Int: SIMD3<UInt8>]] = [:]
    private var vertexColorScore: [UUID: [Int: Float]] = [:]
    private var vertexPaintCursor: [UUID: Int] = [:]
    private var maxRangeMeters: Float = 5.0
    private var captureRGB: Bool = true
    private var showMeshOverlay: Bool = true
    private var datasetMode: Bool = false
    private var datasetInterval: TimeInterval = 0.7
    private var lastDatasetTime: TimeInterval = 0
    private var lastColorSampleTime: TimeInterval = 0
    private var datasetDir: URL?
    private var datasetFrames: [[String: Any]] = []
    private var datasetIntrinsics: simd_float3x3?
    private var datasetImageSize: CGSize = .zero

    override init() {
        super.init()
        isSupported = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
        arView.environment.sceneUnderstanding.options.insert(.occlusion)
        arView.environment.sceneUnderstanding.options.insert(.physics)
        applyDebugOptions()
    }

    func configure(
        maxRange: Double,
        captureColors: Bool,
        showOverlay: Bool,
        datasetMode: Bool,
        datasetInterval: Double
    ) {
        self.maxRangeMeters = Float(maxRange)
        self.captureRGB = captureColors
        self.showMeshOverlay = showOverlay
        self.datasetMode = datasetMode
        self.datasetInterval = datasetInterval
        applyDebugOptions()
    }

    func applyDebugOptions() {
        if showMeshOverlay {
            arView.debugOptions.insert(.showSceneUnderstanding)
        } else {
            arView.debugOptions.remove(.showSceneUnderstanding)
        }
    }

    func start(reset: Bool = false) {
        guard ARWorldTrackingConfiguration.isSupported else {
            statusText = "ARKit is unavailable on this device (use iPhone 17 Pro)."
            return
        }
        let config = ARWorldTrackingConfiguration()
        config.environmentTexturing = .automatic
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        var semantics: ARConfiguration.FrameSemantics = []
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            semantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            semantics.insert(.sceneDepth)
        }
        config.frameSemantics = semantics

        if reset {
            meshAnchors.removeAll()
            vertexColorCache.removeAll()
            vertexColorScore.removeAll()
            vertexPaintCursor.removeAll()
            anchorCount = 0
            vertexCount = 0
            triangleCount = 0
            colorCoveragePercent = 0
            datasetFrameCount = 0
            datasetFrames.removeAll()
            datasetDir = nil
            arView.session.run(config, options: [.resetTracking, .removeExistingAnchors, .resetSceneReconstruction])
        } else {
            arView.session.run(config, options: [])
        }

        if datasetMode && datasetDir == nil {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dataset_\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tmp.appendingPathComponent("images"), withIntermediateDirectories: true)
            datasetDir = tmp
        }

        isScanning = true
        statusText = datasetMode ? "Move slowly around the object/scene" : "Slowly pan camera across surfaces"
    }

    func pause() {
        arView.session.pause()
        isScanning = false
        statusText = "Paused"
    }

    func reset() {
        start(reset: true)
    }

    func buildSnapshotMesh(useClassificationColors: Bool) -> MeshData {
        var vertices: [MeshVertex] = []
        var indices: [UInt32] = []

        for (id, anchor) in meshAnchors {
            let geom = anchor.geometry
            let vCount = geom.vertices.count
            let fCount = geom.faces.count
            let baseIndex = UInt32(vertices.count)
            let colorsForAnchor = vertexColorCache[id] ?? [:]

            // Determine per-vertex classification from faces (best effort)
            var vertexCls = [UInt8](repeating: 0, count: vCount)
            if let clsSource = geom.classification {
                let clsPtr = clsSource.buffer.contents()
                let facePtr = geom.faces.buffer.contents()
                let faceStride = geom.faces.bytesPerIndex
                let idxPerFace = geom.faces.indexCountPerPrimitive
                for f in 0..<fCount {
                    let clsVal = clsPtr.advanced(by: clsSource.offset + clsSource.stride * f).assumingMemoryBound(to: UInt8.self).pointee
                    for k in 0..<idxPerFace {
                        let off = (f * idxPerFace + k) * faceStride
                        let vi: Int = faceStride == 4
                            ? Int(facePtr.advanced(by: off).assumingMemoryBound(to: UInt32.self).pointee)
                            : Int(facePtr.advanced(by: off).assumingMemoryBound(to: UInt16.self).pointee)
                        if vi < vCount { vertexCls[vi] = clsVal }
                    }
                }
            }

            let vPtr = geom.vertices.buffer.contents()
            let nPtr = geom.normals.buffer.contents()
            let transform = anchor.transform
            let normalMat = simd_float3x3(
                SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
                SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
                SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
            )

            for i in 0..<vCount {
                let localPos = vPtr.advanced(by: geom.vertices.offset + geom.vertices.stride * i)
                    .assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let worldPos4 = transform * SIMD4(localPos.x, localPos.y, localPos.z, 1.0)
                let worldPos = SIMD3(worldPos4.x, worldPos4.y, worldPos4.z)

                let localNorm = nPtr.advanced(by: geom.normals.offset + geom.normals.stride * i)
                    .assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let worldNorm = simd_normalize(normalMat * localNorm)
                let safeNorm = worldNorm.x.isNaN ? SIMD3<Float>(0, 1, 0) : worldNorm

                let col: SIMD3<UInt8>
                if let rgb = colorsForAnchor[i], !useClassificationColors {
                    col = rgb
                } else if useClassificationColors, let arCls = ARMeshClassification(rawValue: Int(vertexCls[i])) {
                    col = ColorSampler.color(for: arCls)
                } else {
                    col = colorsForAnchor[i] ?? SIMD3(190, 200, 212)
                }

                vertices.append(MeshVertex(position: worldPos, normal: safeNorm, color: col, classification: vertexCls[i]))
            }

            let facePtr = geom.faces.buffer.contents()
            let faceStride = geom.faces.bytesPerIndex
            let idxPerFace = geom.faces.indexCountPerPrimitive
            if idxPerFace == 3 {
                for f in 0..<fCount {
                    for k in 0..<3 {
                        let off = (f * 3 + k) * faceStride
                        let vi: UInt32 = faceStride == 4
                            ? facePtr.advanced(by: off).assumingMemoryBound(to: UInt32.self).pointee
                            : UInt32(facePtr.advanced(by: off).assumingMemoryBound(to: UInt16.self).pointee)
                        indices.append(baseIndex + vi)
                    }
                }
            }
        }

        return MeshData(vertices: vertices, indices: indices)
    }

    func finalizeDatasetDirectory() -> (url: URL, frameCount: Int)? {
        guard let dir = datasetDir, !datasetFrames.isEmpty else { return nil }
        var root: [String: Any] = [
            "camera_model": "OPENCV",
            "frames": datasetFrames
        ]
        if let intr = datasetIntrinsics {
            root["fl_x"] = Double(intr.columns.0.x)
            root["fl_y"] = Double(intr.columns.1.y)
            root["cx"] = Double(intr.columns.2.x)
            root["cy"] = Double(intr.columns.2.y)
            root["w"] = Int(datasetImageSize.width)
            root["h"] = Int(datasetImageSize.height)
        }
        let jsonURL = dir.appendingPathComponent("transforms.json")
        if let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted]) {
            try? data.write(to: jsonURL, options: .atomic)
        }
        let count = datasetFrames.count
        datasetDir = nil
        datasetFrames = []
        return (dir, count)
    }

    // MARK: - ARSessionDelegate

    nonisolated func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        let meshes = anchors.compactMap { $0 as? ARMeshAnchor }
        guard !meshes.isEmpty else { return }
        Task { @MainActor in
            for m in meshes { self.meshAnchors[m.identifier] = m }
            self.recomputeCounts()
        }
    }

    nonisolated func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        let meshes = anchors.compactMap { $0 as? ARMeshAnchor }
        guard !meshes.isEmpty else { return }
        Task { @MainActor in
            for m in meshes { self.meshAnchors[m.identifier] = m }
            self.recomputeCounts()
        }
    }

    nonisolated func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        let ids = anchors.compactMap { ($0 as? ARMeshAnchor)?.identifier }
        guard !ids.isEmpty else { return }
        Task { @MainActor in
            for id in ids {
                self.meshAnchors.removeValue(forKey: id)
                self.vertexColorCache.removeValue(forKey: id)
                self.vertexColorScore.removeValue(forKey: id)
                self.vertexPaintCursor.removeValue(forKey: id)
            }
            self.recomputeCounts()
        }
    }

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let state = frame.camera.trackingState
        let now = frame.timestamp
        Task { @MainActor in
            switch state {
            case .normal:
                self.trackingQuality = "Tracking Good"
            case .limited(let reason):
                switch reason {
                case .excessiveMotion: self.trackingQuality = "Move slower"
                case .insufficientFeatures: self.trackingQuality = "Point at textured area"
                case .initializing: self.trackingQuality = "Initializing..."
                case .relocalizing: self.trackingQuality = "Relocalizing..."
                @unknown default: self.trackingQuality = "Limited"
                }
            case .notAvailable:
                self.trackingQuality = "Not Available"
            }

            let therm = ProcessInfo.processInfo.thermalState
            self.thermalWarning = (therm == .serious || therm == .critical)

            guard self.isScanning else { return }

            // Paint RGB vertex colors at ~6 Hz using quality-weighted progressive coverage
            if self.captureRGB && !self.datasetMode && (now - self.lastColorSampleTime) > 0.16 {
                self.lastColorSampleTime = now
                self.paintVisibleVertices(from: frame)
            }

            // Capture keyframe dataset for Gaussian Splatting / NeRF / Photogrammetry
            if self.datasetMode && (now - self.lastDatasetTime) >= self.datasetInterval {
                self.lastDatasetTime = now
                self.captureDatasetFrame(frame)
            }
        }
    }

    private func recomputeCounts() {
        anchorCount = meshAnchors.count
        var v = 0, t = 0
        for m in meshAnchors.values {
            v += m.geometry.vertices.count
            t += m.geometry.faces.count
        }
        vertexCount = v
        triangleCount = t
    }

    private func paintVisibleVertices(from frame: ARFrame) {
        let pixelBuffer = frame.capturedImage
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let imgRes = frame.camera.imageResolution
        let camTransform = frame.camera.transform
        let camPos = SIMD3<Float>(camTransform.columns.3.x, camTransform.columns.3.y, camTransform.columns.3.z)
        let camForward = -SIMD3<Float>(camTransform.columns.2.x, camTransform.columns.2.y, camTransform.columns.2.z)
        let maxR2 = maxRangeMeters * maxRangeMeters

        var totalPainted = 0
        var totalVerts = 0

        for (id, anchor) in meshAnchors {
            let geom = anchor.geometry
            let vCount = geom.vertices.count
            totalVerts += vCount
            guard vCount > 0 else { continue }

            // Quick frustum-center distance check to skip anchors behind or too far from camera
            let anchorPos = SIMD3<Float>(anchor.transform.columns.3.x, anchor.transform.columns.3.y, anchor.transform.columns.3.z)
            let toAnchor = anchorPos - camPos
            let anchorDist2 = simd_length_squared(toAnchor)
            if anchorDist2 > (maxRangeMeters + 2.5) * (maxRangeMeters + 2.5) {
                totalPainted += vertexColorCache[id]?.count ?? 0
                continue
            }
            if anchorDist2 > 2.25 && simd_dot(simd_normalize(toAnchor), camForward) < -0.15 {
                totalPainted += vertexColorCache[id]?.count ?? 0
                continue
            }

            let vPtr = geom.vertices.buffer.contents()
            let nPtr = geom.normals.buffer.contents()
            let t = anchor.transform
            let normalMat = simd_float3x3(
                SIMD3(t.columns.0.x, t.columns.0.y, t.columns.0.z),
                SIMD3(t.columns.1.x, t.columns.1.y, t.columns.1.z),
                SIMD3(t.columns.2.x, t.columns.2.y, t.columns.2.z)
            )

            var colorMap = vertexColorCache[id] ?? [:]
            var scoreMap = vertexColorScore[id] ?? [:]
            let budget = min(vCount, 420)
            var cursor = vertexPaintCursor[id] ?? 0

            for _ in 0..<budget {
                let i = cursor % vCount
                cursor += 1

                let localPos = vPtr.advanced(by: geom.vertices.offset + geom.vertices.stride * i)
                    .assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let world4 = t * SIMD4(localPos.x, localPos.y, localPos.z, 1.0)
                let world = SIMD3(world4.x, world4.y, world4.z)
                let toCam = camPos - world
                let d2 = simd_length_squared(toCam)
                guard d2 <= maxR2 && d2 > 0.02 else { continue }

                let dist = sqrt(d2)
                let localNorm = nPtr.advanced(by: geom.normals.offset + geom.normals.stride * i)
                    .assumingMemoryBound(to: SIMD3<Float>.self).pointee
                let worldNorm = simd_normalize(normalMat * localNorm)
                let facing = simd_dot(worldNorm, toCam / dist)
                // Ignore back-facing or very oblique grazing angles for sharp colors
                guard facing > 0.22 else { continue }

                let pt = frame.camera.projectPoint(world, orientation: .landscapeRight, viewportSize: imgRes)
                let nx = Float(pt.x / imgRes.width)
                let ny = Float(pt.y / imgRes.height)
                guard nx > 0.03 && nx < 0.97 && ny > 0.03 && ny < 0.97 else { continue }

                // Quality score favors straight-on, close-up, centered pixels
                let centerBias = 1.0 - min(hypot(nx - 0.5, ny - 0.5), 0.7) * 0.45
                let score = (facing * centerBias) / max(dist, 0.25)

                let prevScore = scoreMap[i] ?? 0
                if score > prevScore * 0.95,
                   let rgb = ColorSampler.sampleRGB(from: pixelBuffer, normalizedX: nx, normalizedY: ny) {
                    if let existing = colorMap[i], prevScore > 0 {
                        // Gently blend with prior good sample to reduce sensor noise
                        let wNew: Float = score >= prevScore ? 0.65 : 0.35
                        let wOld: Float = 1.0 - wNew
                        colorMap[i] = SIMD3<UInt8>(
                            UInt8(clamping: Int((Float(rgb.x) * wNew + Float(existing.x) * wOld).rounded())),
                            UInt8(clamping: Int((Float(rgb.y) * wNew + Float(existing.y) * wOld).rounded())),
                            UInt8(clamping: Int((Float(rgb.z) * wNew + Float(existing.z) * wOld).rounded()))
                        )
                    } else {
                        colorMap[i] = rgb
                    }
                    scoreMap[i] = max(prevScore, score)
                }
            }

            vertexPaintCursor[id] = cursor % vCount
            vertexColorCache[id] = colorMap
            vertexColorScore[id] = scoreMap
            totalPainted += colorMap.count
        }

        if totalVerts > 0 {
            colorCoveragePercent = min(100, Int((Float(totalPainted) / Float(totalVerts) * 100.0).rounded()))
        }
    }

    private func captureDatasetFrame(_ frame: ARFrame) {
        guard let dir = datasetDir else { return }
        let idx = datasetFrames.count
        let fileName = String(format: "frame_%04d.jpg", idx)
        let fileURL = dir.appendingPathComponent("images").appendingPathComponent(fileName)

        let ciImage = CIImage(cvPixelBuffer: frame.capturedImage)
        let ctx = CIContext()
        if let cg = ctx.createCGImage(ciImage, from: ciImage.extent) {
            let ui = UIImage(cgImage: cg)
            if let jpeg = ui.jpegData(compressionQuality: 0.88) {
                try? jpeg.write(to: fileURL, options: .atomic)
            }
        } else {
            return
        }

        datasetIntrinsics = frame.camera.intrinsics
        datasetImageSize = frame.camera.imageResolution

        let m = frame.camera.transform
        let matrix: [[Float]] = [
            [m.columns.0.x, m.columns.1.x, m.columns.2.x, m.columns.3.x],
            [m.columns.0.y, m.columns.1.y, m.columns.2.y, m.columns.3.y],
            [m.columns.0.z, m.columns.1.z, m.columns.2.z, m.columns.3.z],
            [m.columns.0.w, m.columns.1.w, m.columns.2.w, m.columns.3.w]
        ]

        datasetFrames.append([
            "file_path": "images/\(fileName)",
            "transform_matrix": matrix,
            "timestamp": frame.timestamp
        ])
        datasetFrameCount = datasetFrames.count
    }
}
