import Foundation
import simd

@MainActor
final class ScanStore: ObservableObject {
    @Published private(set) var scans: [ScanRecord] = []

    let baseDirectory: URL
    private let indexURL: URL
    private let fileManager = FileManager.default

    init() {
        let docs = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        baseDirectory = docs.appendingPathComponent("Scans", isDirectory: true)
        indexURL = baseDirectory.appendingPathComponent("index.json")
        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        loadIndex()
    }

    var totalStorageBytes: Int64 {
        scans.reduce(0) { $0 + $1.fileSizeBytes }
    }

    func folder(for record: ScanRecord) -> URL {
        baseDirectory.appendingPathComponent(record.id.uuidString, isDirectory: true)
    }

    func primaryFileURL(for record: ScanRecord) -> URL {
        folder(for: record).appendingPathComponent(record.primaryFileName)
    }

    func usdzURL(for record: ScanRecord) -> URL? {
        guard let name = record.usdzFileName else { return nil }
        let url = folder(for: record).appendingPathComponent(name)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func floorPlanURL(for record: ScanRecord) -> URL? {
        guard let name = record.floorPlanFileName else { return nil }
        let url = folder(for: record).appendingPathComponent(name)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func datasetURL(for record: ScanRecord) -> URL? {
        guard let name = record.datasetDirName else { return nil }
        let url = folder(for: record).appendingPathComponent(name, isDirectory: true)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([ScanRecord].self, from: data) else {
            scans = []
            return
        }
        scans = decoded.sorted { $0.createdAt > $1.createdAt }
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(scans) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func addRecord(_ record: ScanRecord) {
        scans.insert(record, at: 0)
        saveIndex()
    }

    func rename(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = scans.firstIndex(where: { $0.id == id }) else { return }
        scans[idx].name = trimmed
        saveIndex()
    }

    func updateNotes(id: UUID, notes: String) {
        guard let idx = scans.firstIndex(where: { $0.id == id }) else { return }
        scans[idx].notes = notes
        saveIndex()
    }

    func delete(record: ScanRecord) {
        let dir = folder(for: record)
        try? fileManager.removeItem(at: dir)
        scans.removeAll { $0.id == record.id }
        saveIndex()
    }

    func deleteAll() {
        for record in scans {
            try? fileManager.removeItem(at: folder(for: record))
        }
        scans.removeAll()
        saveIndex()
    }

    // MARK: - Save Helpers

    func saveObjectScan(name: String, usdzSourceURL: URL, notes: String = "") throws -> ScanRecord {
        let id = UUID()
        let dir = baseDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let dst = dir.appendingPathComponent("object.usdz")
        try? fileManager.removeItem(at: dst)
        try fileManager.copyItem(at: usdzSourceURL, to: dst)

        let record = ScanRecord(
            id: id,
            name: name,
            kind: .object,
            createdAt: Date(),
            vertexCount: 0,
            triangleCount: 0,
            pointCount: 0,
            frameCount: 0,
            roomCount: 0,
            floorAreaSqM: 0,
            boundingWidth: 0,
            boundingHeight: 0,
            boundingDepth: 0,
            fileSizeBytes: directorySize(dir),
            primaryFileName: "object.usdz",
            usdzFileName: "object.usdz",
            floorPlanFileName: nil,
            datasetDirName: nil,
            notes: notes
        )
        addRecord(record)
        return record
    }

    func saveMeshScan(name: String, mesh: MeshData, notes: String = "") async throws -> ScanRecord {
        let id = UUID()
        let dir = baseDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let plyURL = dir.appendingPathComponent("mesh.ply")
        let usdzURL = dir.appendingPathComponent("model.usdz")

        try await Task.detached(priority: .userInitiated) {
            try MeshExporters.writeBinaryPLY(mesh: mesh, to: plyURL)
            try? MeshExporters.writeUSDZ(mesh: mesh, to: usdzURL)
        }.value

        let b = mesh.bounds
        let sizeBytes = directorySize(dir)
        let record = ScanRecord(
            id: id,
            name: name,
            kind: .mesh,
            createdAt: Date(),
            vertexCount: mesh.vertices.count,
            triangleCount: mesh.triangleCount,
            pointCount: 0,
            frameCount: 0,
            roomCount: 0,
            floorAreaSqM: 0,
            boundingWidth: max(0, b.max.x - b.min.x),
            boundingHeight: max(0, b.max.y - b.min.y),
            boundingDepth: max(0, b.max.z - b.min.z),
            fileSizeBytes: sizeBytes,
            primaryFileName: "mesh.ply",
            usdzFileName: fileManager.fileExists(atPath: usdzURL.path) ? "model.usdz" : nil,
            floorPlanFileName: nil,
            datasetDirName: nil,
            notes: notes
        )
        addRecord(record)
        return record
    }

    func savePointCloudScan(name: String, cloud: PointCloudData, notes: String = "") async throws -> ScanRecord {
        let id = UUID()
        let dir = baseDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let plyURL = dir.appendingPathComponent("points.ply")
        try await Task.detached(priority: .userInitiated) {
            try MeshExporters.writePointCloudPLY(cloud: cloud, to: plyURL)
        }.value

        let b = cloud.bounds
        let record = ScanRecord(
            id: id,
            name: name,
            kind: .pointCloud,
            createdAt: Date(),
            vertexCount: 0,
            triangleCount: 0,
            pointCount: cloud.points.count,
            frameCount: 0,
            roomCount: 0,
            floorAreaSqM: 0,
            boundingWidth: max(0, b.max.x - b.min.x),
            boundingHeight: max(0, b.max.y - b.min.y),
            boundingDepth: max(0, b.max.z - b.min.z),
            fileSizeBytes: directorySize(dir),
            primaryFileName: "points.ply",
            usdzFileName: nil,
            floorPlanFileName: nil,
            datasetDirName: nil,
            notes: notes
        )
        addRecord(record)
        return record
    }

    func saveRoomPlanScan(name: String, plan: FloorPlanData, usdzSourceURL: URL?, notes: String = "") throws -> ScanRecord {
        let id = UUID()
        let dir = baseDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let jsonURL = dir.appendingPathComponent("floorplan.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(plan)
        try data.write(to: jsonURL, options: .atomic)

        var usdzName: String? = nil
        if let src = usdzSourceURL, fileManager.fileExists(atPath: src.path) {
            let dst = dir.appendingPathComponent("room.usdz")
            try? fileManager.removeItem(at: dst)
            try fileManager.copyItem(at: src, to: dst)
            usdzName = "room.usdz"
        }

        let b = plan.bounds
        let record = ScanRecord(
            id: id,
            name: name,
            kind: .roomPlan,
            createdAt: Date(),
            vertexCount: 0,
            triangleCount: 0,
            pointCount: 0,
            frameCount: 0,
            roomCount: plan.roomCount,
            floorAreaSqM: plan.estimatedAreaSqM,
            boundingWidth: Float(max(0, b.maxX - b.minX)),
            boundingHeight: 2.7,
            boundingDepth: Float(max(0, b.maxY - b.minY)),
            fileSizeBytes: directorySize(dir),
            primaryFileName: "floorplan.json",
            usdzFileName: usdzName,
            floorPlanFileName: "floorplan.json",
            datasetDirName: nil,
            notes: notes
        )
        addRecord(record)
        return record
    }

    func saveDatasetScan(name: String, sourceDir: URL, frameCount: Int, notes: String = "") throws -> ScanRecord {
        let id = UUID()
        let dir = baseDirectory.appendingPathComponent(id.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent("dataset", isDirectory: true)
        try fileManager.moveItem(at: sourceDir, to: dst)

        let record = ScanRecord(
            id: id,
            name: name,
            kind: .dataset,
            createdAt: Date(),
            vertexCount: 0,
            triangleCount: 0,
            pointCount: 0,
            frameCount: frameCount,
            roomCount: 0,
            floorAreaSqM: 0,
            boundingWidth: 0,
            boundingHeight: 0,
            boundingDepth: 0,
            fileSizeBytes: directorySize(dir),
            primaryFileName: "dataset/transforms.json",
            usdzFileName: nil,
            floorPlanFileName: nil,
            datasetDirName: "dataset",
            notes: notes
        )
        addRecord(record)
        return record
    }

    // MARK: - Sample Demo Generators (Simulator & Testing)

    func createDemoScans() async {
        // 1. Sample 3D Room Mesh
        let mesh = DemoGenerator.makeStudioRoomMesh()
        _ = try? await saveMeshScan(
            name: "Demo Studio Mesh",
            mesh: mesh,
            notes: "Sample LiDAR mesh generated locally to test 3D viewing, cropping, measuring, and USDZ/OBJ/PLY/STL export."
        )

        // 2. Sample Colored Point Cloud
        let cloud = DemoGenerator.makeLivingRoomPointCloud()
        _ = try? await savePointCloudScan(
            name: "Demo Point Cloud",
            cloud: cloud,
            notes: "Sample Metal-rendered dense colored point cloud (XYZ + RGB)."
        )

        // 3. Sample Parametric Floor Plan
        let plan = DemoGenerator.makeDemoFloorPlan()
        _ = try? saveRoomPlanScan(
            name: "Demo Apartment Plan",
            plan: plan,
            usdzSourceURL: nil,
            notes: "Sample RoomPlan blueprint to test 2D CAD view, DXF export, and PDF report generation."
        )
    }

    private func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }
}

// MARK: - Demo Geometry Generators

enum DemoGenerator {
    static func makeStudioRoomMesh() -> MeshData {
        var vertices: [MeshVertex] = []
        var indices: [UInt32] = []

        func addBox(center: SIMD3<Float>, size: SIMD3<Float>, color: SIMD3<UInt8>, cls: UInt8) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let faces: [(SIMD3<Float>, [SIMD3<Float>])] = [
                (SIMD3(0, 1, 0), [SIMD3(-hx, hy, -hz), SIMD3(-hx, hy, hz), SIMD3(hx, hy, hz), SIMD3(hx, hy, -hz)]),
                (SIMD3(0, -1, 0), [SIMD3(-hx, -hy, hz), SIMD3(-hx, -hy, -hz), SIMD3(hx, -hy, -hz), SIMD3(hx, -hy, hz)]),
                (SIMD3(0, 0, 1), [SIMD3(-hx, -hy, hz), SIMD3(hx, -hy, hz), SIMD3(hx, hy, hz), SIMD3(-hx, hy, hz)]),
                (SIMD3(0, 0, -1), [SIMD3(hx, -hy, -hz), SIMD3(-hx, -hy, -hz), SIMD3(-hx, hy, -hz), SIMD3(hx, hy, -hz)]),
                (SIMD3(1, 0, 0), [SIMD3(hx, -hy, hz), SIMD3(hx, -hy, -hz), SIMD3(hx, hy, -hz), SIMD3(hx, hy, hz)]),
                (SIMD3(-1, 0, 0), [SIMD3(-hx, -hy, -hz), SIMD3(-hx, -hy, hz), SIMD3(-hx, hy, hz), SIMD3(-hx, hy, -hz)])
            ]
            for (n, corners) in faces {
                let base = UInt32(vertices.count)
                for c in corners {
                    vertices.append(MeshVertex(position: center + c, normal: n, color: color, classification: cls))
                }
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }
        }

        // Floor
        addBox(center: SIMD3(0, -0.05, 0), size: SIMD3(5.0, 0.1, 4.0), color: SIMD3(96, 108, 122), cls: 2)
        // Back wall & left wall
        addBox(center: SIMD3(0, 1.35, -2.0), size: SIMD3(5.0, 2.7, 0.12), color: SIMD3(198, 206, 218), cls: 1)
        addBox(center: SIMD3(-2.5, 1.35, 0), size: SIMD3(0.12, 2.7, 4.0), color: SIMD3(178, 192, 208), cls: 1)
        // Desk
        addBox(center: SIMD3(-0.8, 0.74, -1.2), size: SIMD3(1.8, 0.06, 0.8), color: SIMD3(168, 118, 72), cls: 4)
        addBox(center: SIMD3(-1.6, 0.37, -1.2), size: SIMD3(0.08, 0.74, 0.7), color: SIMD3(60, 68, 82), cls: 4)
        addBox(center: SIMD3(0.0, 0.37, -1.2), size: SIMD3(0.08, 0.74, 0.7), color: SIMD3(60, 68, 82), cls: 4)
        // Monitor
        addBox(center: SIMD3(-0.8, 1.12, -1.42), size: SIMD3(0.7, 0.42, 0.04), color: SIMD3(34, 178, 232), cls: 0)
        // Sofa
        addBox(center: SIMD3(1.3, 0.25, 0.3), size: SIMD3(1.0, 0.5, 2.2), color: SIMD3(74, 146, 172), cls: 5)
        addBox(center: SIMD3(1.7, 0.65, 0.3), size: SIMD3(0.22, 0.6, 2.2), color: SIMD3(62, 128, 154), cls: 5)
        // Coffee table
        addBox(center: SIMD3(0.2, 0.24, 0.5), size: SIMD3(0.7, 0.48, 1.1), color: SIMD3(188, 152, 110), cls: 4)

        return MeshData(vertices: vertices, indices: indices)
    }

    static func makeLivingRoomPointCloud() -> PointCloudData {
        var points: [PointCloudPoint] = []
        points.reserveCapacity(18000)

        // Deterministic pseudo-random helper
        var seed: UInt64 = 42_1337
        func nextRand() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float((seed >> 33) & 0xFFFF) / Float(0xFFFF)
        }

        // Floor grid
        for x in stride(from: Float(-2.2), through: 2.2, by: 0.08) {
            for z in stride(from: Float(-1.8), through: 1.8, by: 0.08) {
                let jitter = (nextRand() - 0.5) * 0.015
                let checker = (Int((x + 3) * 2) + Int((z + 3) * 2)) % 2 == 0
                let col: SIMD3<UInt8> = checker ? SIMD3(82, 98, 118) : SIMD3(64, 78, 96)
                points.append(PointCloudPoint(position: SIMD3(x, jitter, z), color: col, confidence: 2))
            }
        }
        // Walls
        for x in stride(from: Float(-2.2), through: 2.2, by: 0.07) {
            for y in stride(from: Float(0.0), through: 2.4, by: 0.07) {
                let n = (nextRand() - 0.5) * 0.018
                points.append(PointCloudPoint(position: SIMD3(x, y, -1.8 + n), color: SIMD3(195, 208, 224), confidence: 2))
            }
        }
        for z in stride(from: Float(-1.8), through: 1.8, by: 0.07) {
            for y in stride(from: Float(0.0), through: 2.4, by: 0.07) {
                let n = (nextRand() - 0.5) * 0.018
                points.append(PointCloudPoint(position: SIMD3(-2.2 + n, y, z), color: SIMD3(168, 184, 204), confidence: 2))
            }
        }
        // Central sculptural pedestal & sphere
        for _ in 0..<2600 {
            let u = nextRand() * 2 - 1
            let theta = nextRand() * Float.pi * 2
            let s = sqrt(max(0, 1 - u * u))
            let r: Float = 0.52 + (nextRand() - 0.5) * 0.02
            let pos = SIMD3(r * s * cos(theta), 0.95 + r * u, r * s * sin(theta))
            let hue = UInt8(clamping: Int(120 + u * 110))
            points.append(PointCloudPoint(position: pos, color: SIMD3(35, hue, 245), confidence: 2))
        }
        return PointCloudData(points: points)
    }

    static func makeDemoFloorPlan() -> FloorPlanData {
        let elements: [FloorPlanElement] = [
            FloorPlanElement(type: .wall, category: "wall", start: Vec2D(x: 0, y: 0), end: Vec2D(x: 5.4, y: 0), width: 5.4, height: 2.75, depth: 0.14, center: Vec2D(x: 2.7, y: 0), rotationRadians: 0),
            FloorPlanElement(type: .wall, category: "wall", start: Vec2D(x: 5.4, y: 0), end: Vec2D(x: 5.4, y: 4.2), width: 4.2, height: 2.75, depth: 0.14, center: Vec2D(x: 5.4, y: 2.1), rotationRadians: .pi / 2),
            FloorPlanElement(type: .wall, category: "wall", start: Vec2D(x: 5.4, y: 4.2), end: Vec2D(x: 0, y: 4.2), width: 5.4, height: 2.75, depth: 0.14, center: Vec2D(x: 2.7, y: 4.2), rotationRadians: .pi),
            FloorPlanElement(type: .wall, category: "wall", start: Vec2D(x: 0, y: 4.2), end: Vec2D(x: 0, y: 0), width: 4.2, height: 2.75, depth: 0.14, center: Vec2D(x: 0, y: 2.1), rotationRadians: -.pi / 2),
            FloorPlanElement(type: .door, category: "door", start: Vec2D(x: 0.6, y: 4.2), end: Vec2D(x: 1.5, y: 4.2), width: 0.9, height: 2.1, depth: 0.08, center: Vec2D(x: 1.05, y: 4.2), rotationRadians: 0, isOpen: false),
            FloorPlanElement(type: .window, category: "window", start: Vec2D(x: 1.6, y: 0), end: Vec2D(x: 3.6, y: 0), width: 2.0, height: 1.4, depth: 0.1, center: Vec2D(x: 2.6, y: 0), rotationRadians: 0),
            FloorPlanElement(type: .object, category: "sofa", start: Vec2D(x: 1.1, y: 1.5), end: Vec2D(x: 3.3, y: 1.5), width: 2.2, height: 0.85, depth: 0.95, center: Vec2D(x: 2.2, y: 1.5), rotationRadians: 0),
            FloorPlanElement(type: .object, category: "table", start: Vec2D(x: 1.6, y: 2.65), end: Vec2D(x: 2.8, y: 2.65), width: 1.2, height: 0.48, depth: 0.7, center: Vec2D(x: 2.2, y: 2.65), rotationRadians: 0),
            FloorPlanElement(type: .object, category: "bed", start: Vec2D(x: 4.4, y: 1.1), end: Vec2D(x: 4.4, y: 3.1), width: 1.6, height: 0.55, depth: 2.0, center: Vec2D(x: 4.4, y: 2.1), rotationRadians: 0),
            FloorPlanElement(type: .object, category: "storage", start: Vec2D(x: 0.25, y: 0.8), end: Vec2D(x: 0.75, y: 0.8), width: 0.5, height: 2.0, depth: 1.2, center: Vec2D(x: 0.5, y: 1.2), rotationRadians: 0)
        ]
        return FloorPlanData(
            name: "Demo Apartment Plan",
            createdAt: Date(),
            elements: elements,
            estimatedAreaSqM: 22.68,
            estimatedPerimeterM: 19.2,
            roomCount: 1
        )
    }
}
