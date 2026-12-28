import Foundation
import SwiftUI

@MainActor
final class AppSettings: ObservableObject {
    @AppStorage("measurementUnit") var unitRaw: String = MeasurementUnit.metric.rawValue {
        willSet { objectWillChange.send() }
    }
    @AppStorage("maxScanRangeMeters") var maxScanRangeMeters: Double = 5.0 {
        willSet { objectWillChange.send() }
    }
    @AppStorage("pointCloudVoxelMM") var pointCloudVoxelMM: Double = 25.0 {
        willSet { objectWillChange.send() }
    }
    @AppStorage("pointCloudStride") var pointCloudStride: Int = 3 {
        willSet { objectWillChange.send() }
    }
    @AppStorage("minConfidenceLevel") var minConfidenceLevel: Int = 1 {
        willSet { objectWillChange.send() }
    }
    @AppStorage("captureVertexColors") var captureVertexColors: Bool = true {
        willSet { objectWillChange.send() }
    }
    @AppStorage("showClassificationColors") var showClassificationColors: Bool = true {
        willSet { objectWillChange.send() }
    }
    @AppStorage("hapticsEnabled") var hapticsEnabled: Bool = true {
        willSet { objectWillChange.send() }
    }
    @AppStorage("datasetCaptureInterval") var datasetCaptureInterval: Double = 0.7 {
        willSet { objectWillChange.send() }
    }

    var unit: MeasurementUnit {
        get { MeasurementUnit(rawValue: unitRaw) ?? .metric }
        set { unitRaw = newValue.rawValue }
    }

    func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard hapticsEnabled else { return }
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }
}
