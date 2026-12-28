import Foundation
import simd
import ModelIO
import MetalKit

enum ExportError: LocalizedError {
    case emptyGeometry
    case unsupportedFormat(String)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyGeometry: return "The scan contains no geometry to export."
        case .unsupportedFormat(let msg): return msg
        case .writeFailed(let msg): return "Export failed: \(msg)"
        }
    }
}

enum MeshExporters {
    // MARK: - Binary Little-Endian PLY (Mesh with XYZ + Normal + RGB)
    static func writeBinaryPLY(mesh: MeshData, to url: URL) throws {
        guard !mesh.vertices.isEmpty else { throw ExportError.emptyGeometry }
        var data = Data()
        let header = """
        ply
        format binary_little_endian 1.0
        comment Exported by LidarStudioPro
        element vertex \(mesh.vertices.count)
        property float x
        property float y
        property float z
        property float nx
        property float ny
        property float nz
        property uchar red
        property uchar green
        property uchar blue
        element face \(mesh.triangleCount)
        property list uchar int vertex_indices
        end_header\n
        """
        data.append(contentsOf: header.utf8)
        data.reserveCapacity(data.count + mesh.vertices.count * 27 + mesh.triangleCount * 13)

        for v in mesh.vertices {
            let values: [Float] = [v.position.x, v.position.y, v.position.z, v.normal.x, v.normal.y, v.normal.z]
            values.withUnsafeBytes { data.append(contentsOf: $0) }
            data.append(v.color.x)
            data.append(v.color.y)
            data.append(v.color.z)
        }

        var t = 0
        while t + 2 < mesh.indices.count {
            let count: UInt8 = 3
            data.append(count)
            let tri: [Int32] = [Int32(mesh.indices[t]), Int32(mesh.indices[t + 1]), Int32(mesh.indices[t + 2])]
            tri.withUnsafeBytes { data.append(contentsOf: $0) }
            t += 3
        }
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Binary Little-Endian PLY (Point Cloud XYZ + RGB + confidence)
    static func writePointCloudPLY(cloud: PointCloudData, to url: URL) throws {
        guard !cloud.points.isEmpty else { throw ExportError.emptyGeometry }
        var data = Data()
        let header = """
        ply
        format binary_little_endian 1.0
        comment Exported by LidarStudioPro (Point Cloud)
        element vertex \(cloud.points.count)
        property float x
        property float y
        property float z
        property uchar red
        property uchar green
        property uchar blue
        property uchar confidence
        end_header\n
        """
        data.append(contentsOf: header.utf8)
        data.reserveCapacity(data.count + cloud.points.count * 16)

        for p in cloud.points {
            var pos: [Float] = [p.position.x, p.position.y, p.position.z]
            pos.withUnsafeBytes { data.append(contentsOf: $0) }
            data.append(p.color.x)
            data.append(p.color.y)
            data.append(p.color.z)
            data.append(p.confidence)
        }
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Wavefront OBJ (with vertex RGB colors + normals)
    static func writeOBJ(mesh: MeshData, to url: URL) throws {
        guard !mesh.vertices.isEmpty else { throw ExportError.emptyGeometry }
        var lines = String()
        lines.reserveCapacity(mesh.vertices.count * 64 + mesh.triangleCount * 32)
        lines += "# Exported by LidarStudioPro\n"
        for v in mesh.vertices {
            let r = Float(v.color.x) / 255.0
            let g = Float(v.color.y) / 255.0
            let b = Float(v.color.z) / 255.0
            lines += String(format: "v %.5f %.5f %.5f %.4f %.4f %.4f\n", v.position.x, v.position.y, v.position.z, r, g, b)
        }
        for v in mesh.vertices {
            lines += String(format: "vn %.4f %.4f %.4f\n", v.normal.x, v.normal.y, v.normal.z)
        }
        var t = 0
        while t + 2 < mesh.indices.count {
            let i0 = mesh.indices[t] + 1
            let i1 = mesh.indices[t + 1] + 1
            let i2 = mesh.indices[t + 2] + 1
            lines += "f \(i0)//\(i0) \(i1)//\(i1) \(i2)//\(i2)\n"
            t += 3
        }
        try lines.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Binary STL (3D Printing Ready)
    static func writeBinarySTL(mesh: MeshData, to url: URL) throws {
        guard mesh.triangleCount > 0 else { throw ExportError.emptyGeometry }
        var data = Data(count: 80) // 80-byte header
        let title = "LidarStudioPro Binary STL".utf8
        for (i, byte) in title.enumerated() where i < 80 {
            data[i] = byte
        }
        var triCount = UInt32(mesh.triangleCount)
        withUnsafeBytes(of: &triCount) { data.append(contentsOf: $0) }
        data.reserveCapacity(84 + mesh.triangleCount * 50)

        var t = 0
        while t + 2 < mesh.indices.count {
            let p0 = mesh.vertices[Int(mesh.indices[t])].position
            let p1 = mesh.vertices[Int(mesh.indices[t + 1])].position
            let p2 = mesh.vertices[Int(mesh.indices[t + 2])].position
            let n = simd_normalize(simd_cross(p1 - p0, p2 - p0))
            let safeN = n.x.isNaN ? SIMD3<Float>(0, 1, 0) : n
            let floats: [Float] = [
                safeN.x, safeN.y, safeN.z,
                p0.x, p0.y, p0.z,
                p1.x, p1.y, p1.z,
                p2.x, p2.y, p2.z
            ]
            floats.withUnsafeBytes { data.append(contentsOf: $0) }
            var attr: UInt16 = 0
            withUnsafeBytes(of: &attr) { data.append(contentsOf: $0) }
            t += 3
        }
        try data.write(to: url, options: .atomic)
    }

    // MARK: - ASCII XYZ (Point Cloud: X Y Z R G B)
    static func writeXYZ(points: [PointCloudPoint], to url: URL) throws {
        guard !points.isEmpty else { throw ExportError.emptyGeometry }
        var text = String()
        text.reserveCapacity(points.count * 40)
        for p in points {
            text += String(format: "%.5f %.5f %.5f %d %d %d\n", p.position.x, p.position.y, p.position.z, p.color.x, p.color.y, p.color.z)
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - USDZ via ModelIO
    static func writeUSDZ(mesh: MeshData, to url: URL) throws {
        guard !mesh.vertices.isEmpty && mesh.triangleCount > 0 else {
            throw ExportError.emptyGeometry
        }

        let allocator = MDLMeshBufferDataAllocator()
        var positions: [Float] = []
        var normals: [Float] = []
        var colors: [Float] = []
        positions.reserveCapacity(mesh.vertices.count * 3)
        normals.reserveCapacity(mesh.vertices.count * 3)
        colors.reserveCapacity(mesh.vertices.count * 4)

        for v in mesh.vertices {
            positions.append(v.position.x)
            positions.append(v.position.y)
            positions.append(v.position.z)
            normals.append(v.normal.x)
            normals.append(v.normal.y)
            normals.append(v.normal.z)
            colors.append(Float(v.color.x) / 255.0)
            colors.append(Float(v.color.y) / 255.0)
            colors.append(Float(v.color.z) / 255.0)
            colors.append(1.0)
        }

        let posData = positions.withUnsafeBytes { Data($0) }
        let normData = normals.withUnsafeBytes { Data($0) }
        let colData = colors.withUnsafeBytes { Data($0) }
        let idxData = mesh.indices.withUnsafeBytes { Data($0) }

        let posBuffer = allocator.newBuffer(with: posData, type: .vertex)
        let normBuffer = allocator.newBuffer(with: normData, type: .vertex)
        let colBuffer = allocator.newBuffer(with: colData, type: .vertex)
        let idxBuffer = allocator.newBuffer(with: idxData, type: .index)

        let descriptor = MDLVertexDescriptor()
        descriptor.attributes[0] = MDLVertexAttribute(name: MDLVertexAttributePosition, format: .float3, offset: 0, bufferIndex: 0)
        descriptor.attributes[1] = MDLVertexAttribute(name: MDLVertexAttributeNormal, format: .float3, offset: 0, bufferIndex: 1)
        descriptor.attributes[2] = MDLVertexAttribute(name: MDLVertexAttributeColor, format: .float4, offset: 0, bufferIndex: 2)
        descriptor.layouts[0] = MDLVertexBufferLayout(stride: MemoryLayout<Float>.stride * 3)
        descriptor.layouts[1] = MDLVertexBufferLayout(stride: MemoryLayout<Float>.stride * 3)
        descriptor.layouts[2] = MDLVertexBufferLayout(stride: MemoryLayout<Float>.stride * 4)

        let submesh = MDLSubmesh(
            indexBuffer: idxBuffer,
            indexCount: mesh.indices.count,
            indexType: .uInt32,
            geometryType: .triangles,
            material: nil
        )

        let mdlMesh = MDLMesh(
            vertexBuffers: [posBuffer, normBuffer, colBuffer],
            vertexCount: mesh.vertices.count,
            descriptor: descriptor,
            submeshes: [submesh]
        )

        let asset = MDLAsset()
        asset.add(mdlMesh)
        try asset.export(to: url)
    }

    // MARK: - Binary PLY Reader (Loads back saved Mesh or Point Cloud)
    static func readPLYMesh(from url: URL) throws -> MeshData {
        let data = try Data(contentsOf: url)
        guard let headerEndRange = data.range(of: Data("end_header\n".utf8)),
              let headerStr = String(data: data[..<headerEndRange.lowerBound], encoding: .utf8) else {
            throw ExportError.writeFailed("Invalid PLY header")
        }

        var vertexCount = 0
        var faceCount = 0
        var hasNormal = false
        var hasConfidence = false
        for line in headerStr.components(separatedBy: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 3 && parts[0] == "element" && parts[1] == "vertex" {
                vertexCount = Int(parts[2]) ?? 0
            } else if parts.count == 3 && parts[0] == "element" && parts[1] == "face" {
                faceCount = Int(parts[2]) ?? 0
            } else if parts.count == 3 && parts[0] == "property" && parts[2] == "nx" {
                hasNormal = true
            } else if parts.count == 3 && parts[0] == "property" && parts[2] == "confidence" {
                hasConfidence = true
            }
        }

        var offset = headerEndRange.upperBound
        var vertices: [MeshVertex] = []
        vertices.reserveCapacity(vertexCount)

        let vertexStride = hasNormal ? 27 : (hasConfidence ? 16 : 15)
        for _ in 0..<vertexCount {
            guard offset + vertexStride <= data.count else { break }
            let x = readFloatLE(data, offset); offset += 4
            let y = readFloatLE(data, offset); offset += 4
            let z = readFloatLE(data, offset); offset += 4
            var n = SIMD3<Float>(0, 1, 0)
            if hasNormal {
                n.x = readFloatLE(data, offset); offset += 4
                n.y = readFloatLE(data, offset); offset += 4
                n.z = readFloatLE(data, offset); offset += 4
            }
            let r = data[offset]; offset += 1
            let g = data[offset]; offset += 1
            let b = data[offset]; offset += 1
            if hasConfidence { offset += 1 }
            vertices.append(MeshVertex(position: SIMD3(x, y, z), normal: n, color: SIMD3(r, g, b), classification: 0))
        }

        var indices: [UInt32] = []
        indices.reserveCapacity(faceCount * 3)
        for _ in 0..<faceCount {
            guard offset + 1 <= data.count else { break }
            let cnt = Int(data[offset]); offset += 1
            guard offset + cnt * 4 <= data.count else { break }
            if cnt == 3 {
                let i0 = UInt32(bitPattern: readInt32LE(data, offset)); offset += 4
                let i1 = UInt32(bitPattern: readInt32LE(data, offset)); offset += 4
                let i2 = UInt32(bitPattern: readInt32LE(data, offset)); offset += 4
                indices.append(contentsOf: [i0, i1, i2])
            } else {
                offset += cnt * 4
            }
        }
        return MeshData(vertices: vertices, indices: indices)
    }

    static func readPLYPointCloud(from url: URL) throws -> PointCloudData {
        let data = try Data(contentsOf: url)
        guard let headerEndRange = data.range(of: Data("end_header\n".utf8)),
              let headerStr = String(data: data[..<headerEndRange.lowerBound], encoding: .utf8) else {
            throw ExportError.writeFailed("Invalid PLY header")
        }

        var vertexCount = 0
        var hasNormal = false
        var hasConfidence = false
        for line in headerStr.components(separatedBy: "\n") {
            let parts = line.split(separator: " ")
            if parts.count == 3 && parts[0] == "element" && parts[1] == "vertex" {
                vertexCount = Int(parts[2]) ?? 0
            } else if parts.count == 3 && parts[0] == "property" && parts[2] == "nx" {
                hasNormal = true
            } else if parts.count == 3 && parts[0] == "property" && parts[2] == "confidence" {
                hasConfidence = true
            }
        }

        var offset = headerEndRange.upperBound
        let stride = hasNormal ? 27 : (hasConfidence ? 16 : 15)
        var points: [PointCloudPoint] = []
        points.reserveCapacity(vertexCount)

        for _ in 0..<vertexCount {
            guard offset + stride <= data.count else { break }
            let x = readFloatLE(data, offset); offset += 4
            let y = readFloatLE(data, offset); offset += 4
            let z = readFloatLE(data, offset); offset += 4
            if hasNormal { offset += 12 }
            let r = data[offset]; offset += 1
            let g = data[offset]; offset += 1
            let b = data[offset]; offset += 1
            let conf: UInt8 = hasConfidence ? data[offset] : 2
            if hasConfidence { offset += 1 }
            points.append(PointCloudPoint(position: SIMD3(x, y, z), color: SIMD3(r, g, b), confidence: conf))
        }
        return PointCloudData(points: points)
    }

    private static func readFloatLE(_ data: Data, _ offset: Int) -> Float {
        var bits: UInt32 = 0
        bits |= UInt32(data[offset])
        bits |= UInt32(data[offset + 1]) << 8
        bits |= UInt32(data[offset + 2]) << 16
        bits |= UInt32(data[offset + 3]) << 24
        return Float(bitPattern: bits)
    }

    private static func readInt32LE(_ data: Data, _ offset: Int) -> Int32 {
        var bits: UInt32 = 0
        bits |= UInt32(data[offset])
        bits |= UInt32(data[offset + 1]) << 8
        bits |= UInt32(data[offset + 2]) << 16
        bits |= UInt32(data[offset + 3]) << 24
        return Int32(bitPattern: bits)
    }
}
