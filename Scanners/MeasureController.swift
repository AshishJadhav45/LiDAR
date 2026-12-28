import Foundation
import ARKit
import RealityKit
import UIKit
import simd

@MainActor
final class MeasureController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var mode: MeasurementEntry.Mode = .distance
    @Published var currentPoints: [SIMD3<Float>] = []
    @Published var livePreviewDistance: Double?
    @Published var liveAreaSqM: Double?
    @Published var livePerimeterM: Double?
    @Published var liveHeightM: Double?
    @Published var hasReticleHit: Bool = false
    @Published var savedEntries: [MeasurementEntry] = []

    let arView = ARView(frame: .zero)
    private var markerAnchors: [AnchorEntity] = []
    private var lineAnchors: [AnchorEntity] = []
    private var lastReticlePoint: SIMD3<Float>?

    override init() {
        super.init()
        arView.session.delegate = self
        arView.automaticallyConfigureSession = false
    }

    func start() {
        guard ARWorldTrackingConfiguration.isSupported else { return }
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        arView.session.run(config, options: [])
    }

    func pause() {
        arView.session.pause()
    }

    func addPointAtReticle() {
        guard let hit = lastReticlePoint else { return }
        currentPoints.append(hit)
        placeMarker(at: hit)
        if currentPoints.count >= 2 {
            let prev = currentPoints[currentPoints.count - 2]
            placeSegment(from: prev, to: hit)
        }
        recomputeMetrics()
    }

    func undoLast() {
        guard !currentPoints.isEmpty else { return }
        currentPoints.removeLast()
        if let m = markerAnchors.popLast() { arView.scene.removeAnchor(m) }
        if !lineAnchors.isEmpty, let l = lineAnchors.popLast() { arView.scene.removeAnchor(l) }
        recomputeMetrics()
    }

    func commitMeasurement() {
        guard !currentPoints.isEmpty else { return }
        switch mode {
        case .distance:
            if let d = livePerimeterM, currentPoints.count >= 2 {
                savedEntries.insert(MeasurementEntry(mode: .distance, valueMetersOrSqM: d, perimeterMeters: nil, pointCount: currentPoints.count), at: 0)
            }
        case .area:
            if let a = liveAreaSqM, currentPoints.count >= 3 {
                savedEntries.insert(MeasurementEntry(mode: .area, valueMetersOrSqM: a, perimeterMeters: livePerimeterM, pointCount: currentPoints.count), at: 0)
            }
        case .height:
            if let h = liveHeightM, currentPoints.count >= 2 {
                savedEntries.insert(MeasurementEntry(mode: .height, valueMetersOrSqM: h, perimeterMeters: nil, pointCount: currentPoints.count), at: 0)
            }
        }
        clearCurrent()
    }

    func clearCurrent() {
        currentPoints.removeAll()
        for a in markerAnchors { arView.scene.removeAnchor(a) }
        for a in lineAnchors { arView.scene.removeAnchor(a) }
        markerAnchors.removeAll()
        lineAnchors.removeAll()
        liveAreaSqM = nil
        livePerimeterM = nil
        liveHeightM = nil
    }

    private func recomputeMetrics() {
        guard currentPoints.count >= 2 else {
            livePerimeterM = nil
            liveAreaSqM = nil
            liveHeightM = nil
            return
        }

        var total: Double = 0
        for i in 1..<currentPoints.count {
            total += Double(simd_distance(currentPoints[i - 1], currentPoints[i]))
        }
        livePerimeterM = total

        if let first = currentPoints.first, let last = currentPoints.last {
            liveHeightM = Double(abs(last.y - first.y))
        }

        if currentPoints.count >= 3 {
            // Shoelace area on XZ horizontal plane
            var sum: Double = 0
            for i in 0..<currentPoints.count {
                let p0 = currentPoints[i]
                let p1 = currentPoints[(i + 1) % currentPoints.count]
                sum += Double(p0.x * p1.z - p1.x * p0.z)
            }
            liveAreaSqM = abs(sum) * 0.5
        } else {
            liveAreaSqM = nil
        }
    }

    private func placeMarker(at pos: SIMD3<Float>) {
        let anchor = AnchorEntity(world: pos)
        let sphere = ModelEntity(
            mesh: .generateSphere(radius: 0.012),
            materials: [SimpleMaterial(color: UIColor(red: 0.08, green: 0.85, blue: 1.0, alpha: 1.0), isMetallic: false)]
        )
        anchor.addChild(sphere)
        arView.scene.addAnchor(anchor)
        markerAnchors.append(anchor)
    }

    private func placeSegment(from a: SIMD3<Float>, to b: SIMD3<Float>) {
        let dist = simd_distance(a, b)
        guard dist > 0.005 else { return }
        let mid = (a + b) * 0.5
        let anchor = AnchorEntity(world: mid)
        let cyl = ModelEntity(
            mesh: .generateCylinder(height: dist, radius: 0.0035),
            materials: [SimpleMaterial(color: .white, isMetallic: false)]
        )
        let dir = simd_normalize(b - a)
        let up = SIMD3<Float>(0, 1, 0)
        cyl.orientation = simd_quatf(from: up, to: dir)
        anchor.addChild(cyl)
        arView.scene.addAnchor(anchor)
        lineAnchors.append(anchor)
    }

    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        Task { @MainActor in
            let center = CGPoint(x: self.arView.bounds.midX, y: self.arView.bounds.midY)
            guard center.x > 0, center.y > 0 else { return }
            let results = self.arView.raycast(from: center, allowing: .estimatedPlane, alignment: .any)
            if let first = results.first {
                let col = first.worldTransform.columns.3
                let pt = SIMD3<Float>(col.x, col.y, col.z)
                self.lastReticlePoint = pt
                self.hasReticleHit = true
                if let last = self.currentPoints.last {
                    self.livePreviewDistance = Double(simd_distance(last, pt))
                } else {
                    let cam = frame.camera.transform.columns.3
                    self.livePreviewDistance = Double(simd_distance(SIMD3(cam.x, cam.y, cam.z), pt))
                }
            } else {
                self.hasReticleHit = false
                self.livePreviewDistance = nil
            }
        }
    }

    func exportMeasurementsCSV(unit: MeasurementUnit) -> URL? {
        guard !savedEntries.isEmpty else { return nil }
        var csv = "Mode,Value,Perimeter,Points,Timestamp\n"
        let df = ISO8601DateFormatter()
        for e in savedEntries {
            let val = e.mode == .area ? unit.formatArea(e.valueMetersOrSqM) : unit.formatLength(e.valueMetersOrSqM)
            let per = e.perimeterMeters.map { unit.formatLength($0) } ?? ""
            csv += "\(e.mode.rawValue),\"\(val)\",\"\(per)\",\(e.pointCount),\(df.string(from: e.timestamp))\n"
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LidarStudio_Measurements.csv")
        try? csv.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
