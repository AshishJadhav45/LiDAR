import Foundation
import ARKit
import UIKit
import CoreImage
import CoreVideo

@MainActor
final class DepthInspectorController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var depthImage: UIImage?
    @Published var centerDistanceM: Float = 0
    @Published var minDistanceM: Float = 0
    @Published var maxDistanceM: Float = 0
    @Published var showConfidenceMap: Bool = false
    @Published var rangeCeilingMeters: Float = 5.0
    @Published var isSupported: Bool = false

    private let session = ARSession()
    private var lastRenderTime: TimeInterval = 0
    private var lastRGBImage: UIImage?

    override init() {
        super.init()
        isSupported = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) ||
                      ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth)
        session.delegate = self
    }

    func start() {
        guard ARWorldTrackingConfiguration.isSupported else { return }
        let config = ARWorldTrackingConfiguration()
        var semantics: ARConfiguration.FrameSemantics = []
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            semantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            semantics.insert(.sceneDepth)
        }
        config.frameSemantics = semantics
        session.run(config, options: [])
    }

    func pause() {
        session.pause()
    }

    func saveSnapshotToPhotos() -> Bool {
        guard let img = depthImage else { return false }
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        if let rgb = lastRGBImage {
            UIImageWriteToSavedPhotosAlbum(rgb, nil, nil, nil)
        }
        return true
    }

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let now = frame.timestamp
        Task { @MainActor in
            guard (now - self.lastRenderTime) > 0.08 else { return }
            self.lastRenderTime = now
            self.render(frame: frame)
        }
    }

    private func render(frame: ARFrame) {
        guard let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth else { return }
        let map = showConfidenceMap ? depthData.confidenceMap : depthData.depthMap
        guard let pixelBuffer = map else { return }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let bpr = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }

        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        var minD: Float = 99
        var maxD: Float = 0

        if showConfidenceMap {
            for y in 0..<h {
                let row = base.advanced(by: y * bpr).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w {
                    let c = row[x]
                    let i = (y * w + x) * 4
                    if c >= 2 {
                        rgba[i] = 48; rgba[i + 1] = 228; rgba[i + 2] = 152
                    } else if c == 1 {
                        rgba[i] = 255; rgba[i + 1] = 196; rgba[i + 2] = 61
                    } else {
                        rgba[i] = 255; rgba[i + 1] = 82; rgba[i + 2] = 82
                    }
                    rgba[i + 3] = 255
                }
            }
        } else {
            let ceilRange = max(rangeCeilingMeters, 1.0)
            for y in 0..<h {
                let row = base.advanced(by: y * bpr).assumingMemoryBound(to: Float32.self)
                for x in 0..<w {
                    let d = row[x]
                    let i = (y * w + x) * 4
                    if d.isFinite && d > 0.05 {
                        if d < minD { minD = d }
                        if d > maxD { maxD = d }
                        let t = min(max(d / ceilRange, 0), 1)
                        let col = ColorSampler.depthTurboColor(1.0 - t)
                        rgba[i] = col.x; rgba[i + 1] = col.y; rgba[i + 2] = col.z
                    } else {
                        rgba[i] = 12; rgba[i + 1] = 14; rgba[i + 2] = 22
                    }
                    rgba[i + 3] = 255
                }
            }
            let cx = w / 2, cy = h / 2
            let centerVal = base.advanced(by: cy * bpr).assumingMemoryBound(to: Float32.self)[cx]
            if centerVal.isFinite { centerDistanceM = centerVal }
            minDistanceM = minD < 99 ? minD : 0
            maxDistanceM = maxD
        }

        let cfData = CFDataCreate(nil, rgba, rgba.count)!
        let provider = CGDataProvider(data: cfData)!
        if let cg = CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ) {
            // Rotate from landscape sensor to portrait display
            depthImage = UIImage(cgImage: cg, scale: 1.0, orientation: .right)
        }

        let ci = CIImage(cvPixelBuffer: frame.capturedImage)
        let ctx = CIContext()
        if let cgRGB = ctx.createCGImage(ci, from: ci.extent) {
            lastRGBImage = UIImage(cgImage: cgRGB, scale: 1.0, orientation: .right)
        }
    }
}
