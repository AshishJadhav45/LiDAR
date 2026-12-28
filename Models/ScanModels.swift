import Foundation
import simd
import ARKit
import UIKit
#if canImport(RoomPlan)
import RoomPlan
#endif

enum ScanKind: String, Codable, CaseIterable, Identifiable {
    case object = "object"
    case mesh = "mesh"
    case pointCloud = "point_cloud"
    case roomPlan = "room_plan"
    case dataset = "dataset"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .object: return "3D Object"
        case .mesh: return "3D Mesh"
        case .pointCloud: return "Point Cloud"
        case .roomPlan: return "Floor Plan"
        case .dataset: return "Splat Dataset"
        }
    }

    var icon: String {
        switch self {
        case .object: return "cube.fill"
        case .mesh: return "cube.transparent"
        case .pointCloud: return "circle.grid.3x3.fill"
        case .roomPlan: return "square.split.bottomrightquarter"
        case .dataset: return "camera.metering.matrix"
        }
    }

    var accentName: String {
        switch self {
        case .object: return "pink"
        case .mesh: return "cyan"
        case .pointCloud: return "emerald"
        case .roomPlan: return "amber"
        case .dataset: return "violet"
        }
    }
}

enum MeasurementUnit: String, Codable, CaseIterable, Identifiable {
    case metric
    case imperial

    var id: String { rawValue }

    var label: String {
        switch self {
        case .metric: return "Metric (m / cm)"
        case .imperial: return "Imperial (ft / in)"
        }
    }

    func formatLength(_ meters: Float) -> String {
        formatLength(Double(meters))
    }

    func formatLength(_ meters: Double) -> String {
        switch self {
        case .metric:
            if abs(meters) < 1.0 {
                return String(format: "%.1f cm", meters * 100.0)
            }
            return String(format: "%.2f m", meters)
        case .imperial:
            let totalInches = meters * 39.37007874
            let feet = Int(totalInches / 12.0)
            let inches = totalInches - Double(feet) * 12.0
            if feet == 0 {
                return String(format: "%.1f in", inches)
            }
            return String(format: "%d′ %.1f″", feet, inches)
        }
    }

    func formatArea(_ squareMeters: Double) -> String {
        switch self {
        case .metric:
            return String(format: "%.2f m²", squareMeters)
        case .imperial:
            return String(format: "%.1f ft²", squareMeters * 10.7639104)
        }
    }

    func formatVolume(_ cubicMeters: Double) -> String {
        switch self {
        case .metric:
            return String(format: "%.2f m³", cubicMeters)
        case .imperial:
            return String(format: "%.1f ft³", cubicMeters * 35.3146667)
        }
    }
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case usdz
    case obj
    case ply
    case stl
    case xyz
    case dxf
    case pdf
    case json

    var id: String { rawValue }

    var fileExtension: String { rawValue }

    var displayName: String {
        switch self {
        case .usdz: return "USDZ (AR Quick Look)"
        case .obj: return "OBJ (Mesh + Normals)"
        case .ply: return "PLY (Color / Point Cloud)"
        case .stl: return "STL (3D Printing)"
        case .xyz: return "XYZ (Raw Points)"
        case .dxf: return "DXF (AutoCAD Floor Plan)"
        case .pdf: return "PDF (Blueprint Report)"
        case .json: return "JSON (Structured Data)"
        }
    }

    var subtitle: String {
        switch self {
        case .usdz: return "iOS AR, Vision Pro, RealityKit, Blender"
        case .obj: return "Blender, Maya, Unreal, Unity, MeshLab"
        case .ply: return "CloudCompare, Postshot, Open3D, MeshLab"
        case .stl: return "Bambu Studio, PrusaSlicer, Cura"
        case .xyz: return "GIS, CAD, Leica/Faro pipelines"
        case .dxf: return "AutoCAD, SketchUp, Revit, LibreCAD"
        case .pdf: return "Printable scaled plan with dimensions"
        case .json: return "Raw transforms, walls, or measurements"
        }
    }

    var icon: String {
        switch self {
        case .usdz: return "arkit"
        case .obj: return "cube.fill"
        case .ply: return "sparkles"
        case .stl: return "printer.fill"
        case .xyz: return "dot.scope"
        case .dxf: return "ruler.fill"
        case .pdf: return "doc.richtext.fill"
        case .json: return "curlybraces"
        }
    }
}

enum MeshDisplayStyle: String, CaseIterable, Identifiable {
    case color = "Color"
    case solid = "Clay"
    case wireframe = "Wireframe"

    var id: String { rawValue }
}

struct ScanRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var kind: ScanKind
    var createdAt: Date
    var vertexCount: Int
    var triangleCount: Int
    var pointCount: Int
    var frameCount: Int
    var roomCount: Int
    var floorAreaSqM: Double
    var boundingWidth: Float
    var boundingHeight: Float
    var boundingDepth: Float
    var fileSizeBytes: Int64
    var primaryFileName: String
    var usdzFileName: String?
    var floorPlanFileName: String?
    var datasetDirName: String?
    var notes: String

    var dimensionsSummary: String {
        if boundingWidth == 0 && boundingHeight == 0 && boundingDepth == 0 {
            return "—"
        }
        return String(format: "%.1f × %.1f × %.1f m", boundingWidth, boundingDepth, boundingHeight)
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }
}

// MARK: - Geometry Containers

struct MeshVertex: Sendable {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var color: SIMD3<UInt8> // 0...255 RGB
    var classification: UInt8
}

struct MeshData: Sendable {
    var vertices: [MeshVertex]
    var indices: [UInt32]

    var triangleCount: Int { indices.count / 3 }

    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        guard let first = vertices.first?.position else {
            return (.zero, .zero)
        }
        var lo = first
        var hi = first
        for v in vertices {
            lo = simd_min(lo, v.position)
            hi = simd_max(hi, v.position)
        }
        return (lo, hi)
    }

    func cropped(yMin: Float, yMax: Float, radiusLimit: Float? = nil) -> MeshData {
        var newVerts: [MeshVertex] = []
        newVerts.reserveCapacity(vertices.count)
        var remap = [Int32](repeating: -1, count: vertices.count)
        let center: SIMD3<Float>
        if !vertices.isEmpty {
            let b = bounds
            center = (b.min + b.max) * 0.5
        } else {
            center = .zero
        }

        for (i, v) in vertices.enumerated() {
            if v.position.y < yMin || v.position.y > yMax { continue }
            if let r = radiusLimit {
                let dx = v.position.x - center.x
                let dz = v.position.z - center.z
                if (dx * dx + dz * dz) > r * r { continue }
            }
            remap[i] = Int32(newVerts.count)
            newVerts.append(v)
        }

        var newIndices: [UInt32] = []
        newIndices.reserveCapacity(indices.count)
        var t = 0
        while t + 2 < indices.count {
            let i0 = Int(indices[t])
            let i1 = Int(indices[t + 1])
            let i2 = Int(indices[t + 2])
            if i0 < remap.count, i1 < remap.count, i2 < remap.count {
                let r0 = remap[i0]
                let r1 = remap[i1]
                let r2 = remap[i2]
                if r0 >= 0 && r1 >= 0 && r2 >= 0 {
                    newIndices.append(UInt32(r0))
                    newIndices.append(UInt32(r1))
                    newIndices.append(UInt32(r2))
                }
            }
            t += 3
        }
        return MeshData(vertices: newVerts, indices: newIndices)
    }
}

struct PointCloudPoint: Sendable {
    var position: SIMD3<Float>
    var color: SIMD3<UInt8> // 0...255 RGB
    var confidence: UInt8   // 0, 1, 2
}

struct PointCloudData: Sendable {
    var points: [PointCloudPoint]

    var bounds: (min: SIMD3<Float>, max: SIMD3<Float>) {
        guard let first = points.first?.position else {
            return (.zero, .zero)
        }
        var lo = first
        var hi = first
        for p in points {
            lo = simd_min(lo, p.position)
            hi = simd_max(hi, p.position)
        }
        return (lo, hi)
    }

    func cropped(yMin: Float, yMax: Float, radiusLimit: Float? = nil) -> PointCloudData {
        guard !points.isEmpty else { return self }
        let b = bounds
        let center = (b.min + b.max) * 0.5
        let filtered = points.filter { p in
            guard p.position.y >= yMin && p.position.y <= yMax else { return false }
            if let r = radiusLimit {
                let dx = p.position.x - center.x
                let dz = p.position.z - center.z
                return (dx * dx + dz * dz) <= r * r
            }
            return true
        }
        return PointCloudData(points: filtered)
    }
}

// MARK: - Parametric Floor Plan Models

struct Vec2D: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
}

struct FloorPlanElement: Codable, Identifiable, Equatable, Sendable {
    enum ElementType: String, Codable, Sendable {
        case wall
        case door
        case window
        case opening
        case object
    }

    var id: UUID = UUID()
    var type: ElementType
    var category: String
    var start: Vec2D
    var end: Vec2D
    var width: Double
    var height: Double
    var depth: Double
    var center: Vec2D
    var rotationRadians: Double
    var isOpen: Bool?

    var length: Double {
        hypot(end.x - start.x, end.y - start.y)
    }
}

struct FloorPlanData: Codable, Equatable, Sendable {
    var name: String
    var createdAt: Date
    var elements: [FloorPlanElement]
    var estimatedAreaSqM: Double
    var estimatedPerimeterM: Double
    var roomCount: Int

    var walls: [FloorPlanElement] { elements.filter { $0.type == .wall } }
    var doors: [FloorPlanElement] { elements.filter { $0.type == .door } }
    var windows: [FloorPlanElement] { elements.filter { $0.type == .window } }
    var openings: [FloorPlanElement] { elements.filter { $0.type == .opening } }
    var objects: [FloorPlanElement] { elements.filter { $0.type == .object } }

    var bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude

        for el in elements {
            let pts = [el.start, el.end, el.center]
            for p in pts {
                minX = min(minX, p.x)
                minY = min(minY, p.y)
                maxX = max(maxX, p.x)
                maxY = max(maxY, p.y)
            }
        }
        if minX == Double.greatestFiniteMagnitude {
            return (-2, -2, 2, 2)
        }
        return (minX, minY, maxX, maxY)
    }
}

// MARK: - Measurements & Capabilities

struct MeasurementEntry: Codable, Identifiable, Equatable {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case distance = "Distance"
        case area = "Area"
        case height = "Height"
        var id: String { rawValue }
    }

    var id: UUID = UUID()
    var mode: Mode
    var valueMetersOrSqM: Double
    var perimeterMeters: Double?
    var pointCount: Int
    var timestamp: Date = Date()
}

struct DeviceCapabilities {
    let supportsWorldTracking: Bool
    let supportsSceneReconstructionMesh: Bool
    let supportsSceneReconstructionClassification: Bool
    let supportsSceneDepth: Bool
    let supportsSmoothedSceneDepth: Bool
    let supportsRoomPlan: Bool
    let deviceModel: String

    static func detect() -> DeviceCapabilities {
        let world = ARWorldTrackingConfiguration.isSupported
        let mesh = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        let cls = ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification)
        let depth = ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
        let smoothed = ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth)

        var roomPlanSupported = false
        #if canImport(RoomPlan)
        roomPlanSupported = RoomCaptureSession.isSupported
        #endif

        return DeviceCapabilities(
            supportsWorldTracking: world,
            supportsSceneReconstructionMesh: mesh,
            supportsSceneReconstructionClassification: cls,
            supportsSceneDepth: depth,
            supportsSmoothedSceneDepth: smoothed,
            supportsRoomPlan: roomPlanSupported,
            deviceModel: UIDevice.current.model + " (" + UIDevice.current.systemVersion + ")"
        )
    }
}

