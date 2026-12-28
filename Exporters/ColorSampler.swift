import Foundation
import CoreVideo
import simd
import ARKit

enum ColorSampler {
    /// Converts a single YCbCr (420v/420f) pixel from ARFrame.capturedImage into RGB (0...255)
    static func sampleRGB(
        from pixelBuffer: CVPixelBuffer,
        normalizedX: Float,
        normalizedY: Float
    ) -> SIMD3<UInt8>? {
        let clampedX = min(max(normalizedX, 0), 0.9999)
        let clampedY = min(max(normalizedY, 0), 0.9999)

        let planeCount = CVPixelBufferGetPlaneCount(pixelBuffer)
        guard planeCount >= 2 else { return nil }

        let yWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let yHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let yBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        guard let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0) else { return nil }

        let cbcrWidth = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
        let cbcrHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        let cbcrBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
        guard let cbcrBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else { return nil }

        let px = Int(clampedX * Float(yWidth))
        let py = Int(clampedY * Float(yHeight))
        let cx = Int(clampedX * Float(cbcrWidth))
        let cy = Int(clampedY * Float(cbcrHeight))

        let yPtr = yBase.assumingMemoryBound(to: UInt8.self)
        let cbcrPtr = cbcrBase.assumingMemoryBound(to: UInt8.self)

        let yVal = Float(yPtr[py * yBytesPerRow + px])
        let cbVal = Float(cbcrPtr[cy * cbcrBytesPerRow + cx * 2]) - 128.0
        let crVal = Float(cbcrPtr[cy * cbcrBytesPerRow + cx * 2 + 1]) - 128.0

        let r = yVal + 1.402 * crVal
        let g = yVal - 0.344136 * cbVal - 0.714136 * crVal
        let b = yVal + 1.772 * cbVal

        return SIMD3<UInt8>(
            UInt8(clamping: Int(r.rounded())),
            UInt8(clamping: Int(g.rounded())),
            UInt8(clamping: Int(b.rounded()))
        )
    }

    /// Semantic color for ARMeshClassification values
    static func color(for classification: ARMeshClassification) -> SIMD3<UInt8> {
        switch classification {
        case .wall: return SIMD3(66, 165, 245)
        case .floor: return SIMD3(56, 214, 154)
        case .ceiling: return SIMD3(171, 130, 255)
        case .table: return SIMD3(255, 196, 61)
        case .seat: return SIMD3(255, 118, 117)
        case .window: return SIMD3(94, 234, 255)
        case .door: return SIMD3(255, 159, 67)
        default: return SIMD3(180, 192, 206)
        }
    }

    /// Fast Turbo-inspired perceptual colormap for LiDAR depth visualization (t in 0...1)
    static func depthTurboColor(_ t: Float) -> SIMD3<UInt8> {
        let x = min(max(t, 0.0), 1.0)
        let r = min(max(0.1357 + x * (4.6153 + x * (-42.6603 + x * (132.1310 + x * (-152.9423 + x * 59.2863)))), 0), 1)
        let g = min(max(0.0914 + x * (2.1941 + x * (4.8429 + x * (-14.1850 + x * (4.2772 + x * 2.8295)))), 0), 1)
        let b = min(max(0.1066 + x * (12.6419 + x * (-60.5820 + x * (110.3627 + x * (-89.9031 + x * 27.3482)))), 0), 1)
        return SIMD3(UInt8(r * 255), UInt8(g * 255), UInt8(b * 255))
    }
}
