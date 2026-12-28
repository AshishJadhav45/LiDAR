import Foundation
import ARKit
import RealityKit
import simd
import Combine

struct VoxelKey: Hashable {
    let x: Int32
    let y: Int32
    let z: Int32
}

@MainActor
final class PointCloudScannerController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var isScanning: Bool = false
    @Published var pointCount: Int = 0
    @Published var trackingQuality: String = "Initializing"
    @Published var isSupported: Bool = false
    @Published var previewPoints: [PointCloudPoint] = []

    let arView = ARView(frame: .zero)

    private var voxelMap: [VoxelKey: PointCloudPoint] = [:]
    private var voxelBestDist: [VoxelKey: Float] = [:]
    private var voxelSize: Float = 0.02
    private var strideStep: Int = 2
    private var maxRange: Float = 4.5
    private var minConfidence: UInt8 = 1
    private var maxPointsCap: Int = 500_000
    private var lastCaptureTime: TimeInterval = 0

    override init() {
        super.init()
        isSupported = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) ||
                      ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth)
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
    }

    func configure(voxelMM: Double, stride: Int, maxRange: Double, minConfidence: Int) {
        self.voxelSize = Float(max(voxelMM, 5.0) / 1000.0)
        self.strideStep = max(1, stride)
        self.maxRange = Float(max(maxRange, 0.8))
        self.minConfidence = UInt8(clamping: minConfidence)
    }

    func start(reset: Bool = false) {
        guard ARWorldTrackingConfiguration.isSupported else { return }
        let config = ARWorldTrackingConfiguration()
        var semantics: ARConfiguration.FrameSemantics = []
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            semantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            semantics.insert(.sceneDepth)
        }
        config.frameSemantics = semantics

        if reset {
            voxelMap.removeAll(keepingCapacity: true)
            voxelBestDist.removeAll(keepingCapacity: true)
            previewPoints.removeAll()
            pointCount = 0
            arView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        } else {
            arView.session.run(config, options: [])
        }
        isScanning = true
    }

    func pause() {
        arView.session.pause()
        isScanning = false
    }

    func clear() {
        voxelMap.removeAll(keepingCapacity: false)
        voxelBestDist.removeAll(keepingCapacity: false)
        previewPoints.removeAll()
        pointCount = 0
    }

    func snapshotPointCloud() -> PointCloudData {
        PointCloudData(points: Array(voxelMap.values))
    }

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let state = frame.camera.trackingState
        let now = frame.timestamp
        Task { @MainActor in
            switch state {
            case .normal: self.trackingQuality = "Tracking Good"
            case .limited(.excessiveMotion): self.trackingQuality = "Move slower"
            case .limited(.insufficientFeatures): self.trackingQuality = "Low features"
            default: self.trackingQuality = "Initializing"
            }

            guard self.isScanning,
                  self.voxelMap.count < self.maxPointsCap,
                  (now - self.lastCaptureTime) > 0.14 else { return }
            self.lastCaptureTime = now
            self.ingest(frame: frame)
        }
    }

    private func ingest(frame: ARFrame) {
        guard let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth else { return }
        let depthMap = depthData.depthMap
        let confMap = depthData.confidenceMap
        let colorBuffer = frame.capturedImage

        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        CVPixelBufferLockBaseAddress(colorBuffer, .readOnly)
        if let confMap { CVPixelBufferLockBaseAddress(confMap, .readOnly) }
        defer {
            CVPixelBufferUnlockBaseAddress(depthMap, .readOnly)
            CVPixelBufferUnlockBaseAddress(colorBuffer, .readOnly)
            if let confMap { CVPixelBufferUnlockBaseAddress(confMap, .readOnly) }
        }

        let depthW = CVPixelBufferGetWidth(depthMap)
        let depthH = CVPixelBufferGetHeight(depthMap)
        let depthBPR = CVPixelBufferGetBytesPerRow(depthMap)
        guard let depthBase = CVPixelBufferGetBaseAddress(depthMap) else { return }

        let confBase = confMap.flatMap { CVPixelBufferGetBaseAddress($0) }
        let confBPR = confMap.map { CVPixelBufferGetBytesPerRow($0) } ?? 0

        let intr = frame.camera.intrinsics
        let imgRes = frame.camera.imageResolution
        let scaleX = Float(imgRes.width) / Float(depthW)
        let scaleY = Float(imgRes.height) / Float(depthH)
        let fx = intr.columns.0.x / scaleX
        let fy = intr.columns.1.y / scaleY
        let cx = intr.columns.2.x / scaleX
        let cy = intr.columns.2.y / scaleY

        let camTransform = frame.camera.transform
        let invVoxel = 1.0 / voxelSize

        var y = 0
        while y < depthH {
            let rowPtr = depthBase.advanced(by: y * depthBPR).assumingMemoryBound(to: Float32.self)
            let confRowPtr = confBase?.advanced(by: y * confBPR).assumingMemoryBound(to: UInt8.self)
            var x = 0
            while x < depthW {
                let depth = rowPtr[x]
                let conf: UInt8 = confRowPtr?[x] ?? 2
                if depth.isFinite && depth > 0.15 && depth <= maxRange && conf >= minConfidence {
                    let camX = (Float(x) - cx) * depth / fx
                    let camY = -(Float(y) - cy) * depth / fy
                    let camZ = -depth
                    let world4 = camTransform * SIMD4<Float>(camX, camY, camZ, 1.0)
                    let pos = SIMD3<Float>(world4.x, world4.y, world4.z)

                    let key = VoxelKey(
                        x: Int32(floor(pos.x * invVoxel)),
                        y: Int32(floor(pos.y * invVoxel)),
                        z: Int32(floor(pos.z * invVoxel))
                    )
                    let existingConf = voxelMap[key]?.confidence ?? 0
                    let existingDist = voxelBestDist[key] ?? .greatestFiniteMagnitude
                    // Replace if higher confidence, OR same confidence captured significantly closer (sharper depth)
                    if voxelMap[key] == nil || conf > existingConf || (conf == existingConf && depth + 0.12 < existingDist) {
                        let nx = Float(x) / Float(depthW)
                        let ny = Float(y) / Float(depthH)
                        let col = ColorSampler.sampleRGB(from: colorBuffer, normalizedX: nx, normalizedY: ny) ?? SIMD3(180, 210, 240)
                        voxelMap[key] = PointCloudPoint(position: pos, color: col, confidence: conf)
                        voxelBestDist[key] = depth
                    }
                }
                x += strideStep
            }
            y += strideStep
        }

        pointCount = voxelMap.count
        if previewPoints.count < 40_000 {
            previewPoints = Array(voxelMap.values.prefix(40_000))
        }
    }
}
