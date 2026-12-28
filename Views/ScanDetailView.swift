import SwiftUI
import SceneKit
import simd

struct ScanDetailView: View {
    let record: ScanRecord

    @EnvironmentObject private var store: ScanStore
    @EnvironmentObject private var settings: AppSettings

    @State private var loadedMesh: MeshData?
    @State private var loadedCloud: PointCloudData?
    @State private var loadedPlan: FloorPlanData?

    @State private var displayStyle: MeshDisplayStyle = .color
    @State private var cloudColorMode: Int = 0
    @State private var cloudPointSize: Float = 15.0
    @State private var cropYMin: Float = -5.0
    @State private var cropYMax: Float = 5.0
    @State private var originalYMin: Float = -5.0
    @State private var originalYMax: Float = 5.0
    @State private var showCropControls = false
    @State private var showExportSheet = false
    @State private var showQuickLook = false
    @State private var showRenameAlert = false
    @State private var renameText = ""

    @State private var offlineMeasureDistance: Double?
    @State private var measurePoints: [SIMD3<Float>] = []
    @State private var exportedShareURL: URL?
    @State private var exportError: String?
    @State private var isExporting = false
    @State private var quickLookURL: URL?

    var body: some View {
        VStack(spacing: 0) {
            // Viewer Area
            ZStack {
                viewerContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack {
                    if let d = offlineMeasureDistance {
                        HUDBadge(
                            icon: "ruler",
                            text: "Measured: \(settings.unit.formatLength(d))",
                            color: StudioTheme.amber
                        )
                        .padding(.top, 10)
                    }
                    Spacer()

                    // Viewer toolbar overlay
                    if record.kind == .mesh || record.kind == .pointCloud {
                        HStack(spacing: 10) {
                            if record.kind == .mesh {
                                Picker("Style", selection: $displayStyle) {
                                    ForEach(MeshDisplayStyle.allCases) { s in
                                        Text(s.rawValue).tag(s)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 230)
                            } else {
                                Picker("Color", selection: $cloudColorMode) {
                                    Text("RGB").tag(0)
                                    Text("Height").tag(1)
                                    Text("Conf").tag(2)
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 220)
                            }

                            Button {
                                withAnimation { showCropControls.toggle() }
                            } label: {
                                Image(systemName: "crop")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(showCropControls ? .black : .white)
                                    .padding(9)
                                    .background(showCropControls ? StudioTheme.cyan : .black.opacity(0.6), in: Circle())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 10)
                    }
                }
            }
            .frame(minHeight: 360)

            // Crop & Point Size Panel
            if showCropControls && (record.kind == .mesh || record.kind == .pointCloud) {
                VStack(spacing: 8) {
                    HStack {
                        Text("Floor / Ceiling Trim")
                            .font(.caption.weight(.bold))
                        Spacer()
                        Button("Reset") {
                            cropYMin = originalYMin
                            cropYMax = originalYMax
                        }
                        .font(.caption)
                    }
                    HStack {
                        Text("Min: \(settings.unit.formatLength(cropYMin))").font(.caption2).frame(width: 78, alignment: .leading)
                        Slider(value: $cropYMin, in: originalYMin...max(originalYMin + 0.1, cropYMax - 0.1))
                    }
                    HStack {
                        Text("Max: \(settings.unit.formatLength(cropYMax))").font(.caption2).frame(width: 78, alignment: .leading)
                        Slider(value: $cropYMax, in: min(originalYMax - 0.1, cropYMin + 0.1)...originalYMax)
                    }
                    if record.kind == .pointCloud {
                        HStack {
                            Text("Point Size").font(.caption2).frame(width: 78, alignment: .leading)
                            Slider(value: $cloudPointSize, in: 6...34)
                        }
                    }
                }
                .padding()
                .background(StudioTheme.card)
            }

            // Bottom Action & Metadata Bar
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    if record.kind == .object || record.kind == .mesh || record.kind == .roomPlan {
                        Button {
                            prepareQuickLook()
                        } label: {
                            Label("View in AR", systemImage: "arkit")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(StudioTheme.cardStroke, lineWidth: 1))
                        }
                    }

                    Button {
                        showExportSheet = true
                    } label: {
                        Label("Export / Share", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(StudioTheme.cyan, in: RoundedRectangle(cornerRadius: 12))
                    }
                }

                // Compact Stats
                HStack(spacing: 16) {
                    if record.kind == .object {
                        Label("Textured USDZ", systemImage: "cube.fill")
                    } else if record.kind == .mesh {
                        Label("\(record.triangleCount) tris", systemImage: "triangle")
                        Label("\(record.vertexCount) verts", systemImage: "point.3.connected.trianglepath.dotted")
                    } else if record.kind == .pointCloud {
                        Label("\(record.pointCount) pts", systemImage: "circle.grid.3x3")
                    } else if record.kind == .roomPlan {
                        Label(settings.unit.formatArea(record.floorAreaSqM), systemImage: "square.dashed")
                        Label("\(record.roomCount) room(s)", systemImage: "house")
                    } else {
                        Label("\(record.frameCount) frames", systemImage: "photo.stack")
                    }
                    Spacer()
                    Text(record.formattedSize)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding()
            .background(StudioTheme.bg)
        }
        .background(StudioTheme.bg)
        .navigationTitle(record.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        renameText = record.name
                        showRenameAlert = true
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        store.delete(record: record)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task { loadPayload() }
        .sheet(isPresented: $showExportSheet) { exportSheet }
        .sheet(isPresented: $showQuickLook) {
            if let url = quickLookURL { QuickLookPreview(url: url) }
        }
        .sheet(item: Binding(
            get: { exportedShareURL.map { IdentifiableURL(url: $0) } },
            set: { exportedShareURL = $0?.url }
        )) { item in
            ShareSheet(activityItems: [item.url])
        }
        .alert("Rename Scan", isPresented: $showRenameAlert) {
            TextField("New Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.rename(id: record.id, newName: renameText) }
        }
        .alert("Export Error", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") {}
        } message: {
            Text(exportError ?? "")
        }
    }

    @ViewBuilder
    private var viewerContent: some View {
        switch record.kind {
        case .object:
            if let usdzURL = store.usdzURL(for: record) {
                USDZSceneView(url: usdzURL)
            } else {
                Text("USDZ file not found").foregroundStyle(.secondary)
            }
        case .mesh:
            if let mesh = loadedMesh {
                SceneKitMeshView(
                    mesh: mesh.cropped(yMin: cropYMin, yMax: cropYMax),
                    style: displayStyle,
                    onTapPoint: { pt in
                        if measurePoints.count == 2 { measurePoints.removeAll() }
                        measurePoints.append(pt)
                        if measurePoints.count == 2 {
                            offlineMeasureDistance = Double(simd_distance(measurePoints[0], measurePoints[1]))
                            settings.impact(.light)
                        }
                    }
                )
            } else {
                ProgressView("Loading Mesh...")
            }
        case .pointCloud:
            if let cloud = loadedCloud {
                MetalPointCloudView(
                    points: cloud.points,
                    pointSize: cloudPointSize,
                    yMin: cropYMin,
                    yMax: cropYMax,
                    colorMode: cloudColorMode
                )
            } else {
                ProgressView("Loading Point Cloud...")
            }
        case .roomPlan:
            if let plan = loadedPlan {
                FloorPlan2DView(plan: plan, unit: settings.unit)
            } else {
                ProgressView("Loading Floor Plan...")
            }
        case .dataset:
            VStack(spacing: 12) {
                Image(systemName: "camera.metering.matrix")
                    .font(.system(size: 52))
                    .foregroundStyle(StudioTheme.violet)
                Text("\(record.frameCount) Keyframes Captured")
                    .font(.title3.weight(.bold))
                Text("Includes images/ + transforms.json (OpenCV intrinsics & camera pose matrices) ready for Postshot, Nerfstudio, or Luma Gaussian Splatting.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudioTheme.bg)
        }
    }

    private var exportSheet: some View {
        NavigationStack {
            List {
                ForEach(availableFormats) { fmt in
                    Button {
                        runExport(format: fmt)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: fmt.icon)
                                .font(.title3)
                                .foregroundStyle(StudioTheme.cyan)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(fmt.displayName)
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                Text(fmt.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isExporting { ProgressView() }
                            else { Image(systemName: "square.and.arrow.up").foregroundStyle(.secondary) }
                        }
                        .padding(.vertical, 4)
                    }
                    .disabled(isExporting)
                }
            }
            .navigationTitle("Export Format")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { showExportSheet = false }
                }
            }
        }
    }

    private var availableFormats: [ExportFormat] {
        switch record.kind {
        case .object: return [.usdz]
        case .mesh: return [.usdz, .obj, .ply, .stl, .xyz]
        case .pointCloud: return [.ply, .xyz]
        case .roomPlan: return [.dxf, .pdf, .usdz, .json]
        case .dataset: return [.json]
        }
    }

    private func loadPayload() {
        let url = store.primaryFileURL(for: record)
        switch record.kind {
        case .mesh:
            if let m = try? MeshExporters.readPLYMesh(from: url) {
                loadedMesh = m
                let b = m.bounds
                originalYMin = b.min.y - 0.05
                originalYMax = b.max.y + 0.05
                cropYMin = originalYMin
                cropYMax = originalYMax
            }
        case .pointCloud:
            if let c = try? MeshExporters.readPLYPointCloud(from: url) {
                loadedCloud = c
                let b = c.bounds
                originalYMin = b.min.y - 0.05
                originalYMax = b.max.y + 0.05
                cropYMin = originalYMin
                cropYMax = originalYMax
            }
        case .roomPlan:
            if let data = try? Data(contentsOf: url) {
                let dec = JSONDecoder()
                dec.dateDecodingStrategy = .iso8601
                loadedPlan = try? dec.decode(FloorPlanData.self, from: data)
            }
        case .dataset, .object:
            break
        }
    }

    private func prepareQuickLook() {
        if let existing = store.usdzURL(for: record) {
            quickLookURL = existing
            showQuickLook = true
            return
        }
        guard let mesh = loadedMesh else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).usdz")
        if (try? MeshExporters.writeUSDZ(mesh: mesh.cropped(yMin: cropYMin, yMax: cropYMax), to: tmp)) != nil {
            quickLookURL = tmp
            showQuickLook = true
        }
    }

    private func runExport(format: ExportFormat) {
        isExporting = true
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).\(format.fileExtension)")
        try? FileManager.default.removeItem(at: tmp)

        Task {
            do {
                switch (record.kind, format) {
                case (.mesh, .usdz):
                    guard let m = loadedMesh else { throw ExportError.emptyGeometry }
                    let cropped = m.cropped(yMin: cropYMin, yMax: cropYMax)
                    try MeshExporters.writeUSDZ(mesh: cropped, to: tmp)
                case (.mesh, .obj):
                    guard let m = loadedMesh else { throw ExportError.emptyGeometry }
                    try MeshExporters.writeOBJ(mesh: m.cropped(yMin: cropYMin, yMax: cropYMax), to: tmp)
                case (.mesh, .ply):
                    guard let m = loadedMesh else { throw ExportError.emptyGeometry }
                    try MeshExporters.writeBinaryPLY(mesh: m.cropped(yMin: cropYMin, yMax: cropYMax), to: tmp)
                case (.mesh, .stl):
                    guard let m = loadedMesh else { throw ExportError.emptyGeometry }
                    try MeshExporters.writeBinarySTL(mesh: m.cropped(yMin: cropYMin, yMax: cropYMax), to: tmp)
                case (.mesh, .xyz):
                    guard let m = loadedMesh else { throw ExportError.emptyGeometry }
                    let pts = m.cropped(yMin: cropYMin, yMax: cropYMax).vertices.map {
                        PointCloudPoint(position: $0.position, color: $0.color, confidence: 2)
                    }
                    try MeshExporters.writeXYZ(points: pts, to: tmp)
                case (.pointCloud, .ply):
                    guard let c = loadedCloud else { throw ExportError.emptyGeometry }
                    try MeshExporters.writePointCloudPLY(cloud: c.cropped(yMin: cropYMin, yMax: cropYMax), to: tmp)
                case (.pointCloud, .xyz):
                    guard let c = loadedCloud else { throw ExportError.emptyGeometry }
                    try MeshExporters.writeXYZ(points: c.cropped(yMin: cropYMin, yMax: cropYMax).points, to: tmp)
                case (.roomPlan, .dxf):
                    guard let p = loadedPlan else { throw ExportError.emptyGeometry }
                    try FloorPlanExporters.writeDXF(plan: p, unit: settings.unit, to: tmp)
                case (.roomPlan, .pdf):
                    guard let p = loadedPlan else { throw ExportError.emptyGeometry }
                    try FloorPlanExporters.writePDF(plan: p, unit: settings.unit, to: tmp)
                case (.roomPlan, .usdz), (.object, .usdz):
                    guard let existing = store.usdzURL(for: record) else {
                        throw ExportError.unsupportedFormat("Capture this floor plan on your iPhone 17 Pro with RoomPlan to generate the parametric 3D USDZ model.")
                    }
                    try FileManager.default.copyItem(at: existing, to: tmp)
                case (.roomPlan, .json), (.dataset, .json):
                    try FileManager.default.copyItem(at: store.primaryFileURL(for: record), to: tmp)
                default:
                    throw ExportError.unsupportedFormat("Format not available for this scan type.")
                }

                showExportSheet = false
                try? await Task.sleep(nanoseconds: 250_000_000)
                exportedShareURL = tmp
            } catch {
                exportError = error.localizedDescription
            }
            isExporting = false
        }
    }

    private var safeName: String {
        record.name.replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "/", with: "-")
    }
}

private struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

// MARK: - Interactive SceneKit Mesh Viewer (Color / Clay / Wireframe + Tap-to-Measure)

struct SceneKitMeshView: UIViewRepresentable {
    var mesh: MeshData
    var style: MeshDisplayStyle
    var onTapPoint: ((SIMD3<Float>) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(onTapPoint: onTapPoint) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X

        let scene = SCNScene()
        view.scene = scene

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.scnView = view

        updateGeometry(in: scene)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.onTapPoint = onTapPoint
        guard let scene = uiView.scene else { return }
        updateGeometry(in: scene)
    }

    private func updateGeometry(in scene: SCNScene) {
        scene.rootNode.childNode(withName: "scanMesh", recursively: false)?.removeFromParentNode()
        guard !mesh.vertices.isEmpty && !mesh.indices.isEmpty else { return }

        let positions = mesh.vertices.map { SCNVector3($0.position.x, $0.position.y, $0.position.z) }
        let normals = mesh.vertices.map { SCNVector3($0.normal.x, $0.normal.y, $0.normal.z) }
        let colors = mesh.vertices.map {
            SIMD4<Float>(Float($0.color.x) / 255.0, Float($0.color.y) / 255.0, Float($0.color.z) / 255.0, 1.0)
        }

        let posSrc = SCNGeometrySource(vertices: positions)
        let normSrc = SCNGeometrySource(normals: normals)
        let colData = colors.withUnsafeBytes { Data($0) }
        let colSrc = SCNGeometrySource(
            data: colData,
            semantic: .color,
            vectorCount: colors.count,
            usesFloatComponents: true,
            componentsPerVector: 4,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD4<Float>>.stride
        )

        let element = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
        let geom = SCNGeometry(sources: style == .color ? [posSrc, normSrc, colSrc] : [posSrc, normSrc], elements: [element])

        let mat = SCNMaterial()
        mat.isDoubleSided = true
        mat.lightingModel = .physicallyBased
        switch style {
        case .color:
            mat.fillMode = .fill
            mat.diffuse.contents = UIColor.white
        case .solid:
            mat.fillMode = .fill
            mat.diffuse.contents = UIColor(white: 0.80, alpha: 1.0)
            mat.roughness.contents = 0.72
        case .wireframe:
            mat.fillMode = .lines
            mat.diffuse.contents = UIColor(red: 0.08, green: 0.82, blue: 0.96, alpha: 1.0)
        }
        geom.materials = [mat]

        let node = SCNNode(geometry: geom)
        node.name = "scanMesh"
        scene.rootNode.addChildNode(node)
    }

    final class Coordinator: NSObject {
        weak var scnView: SCNView?
        var onTapPoint: ((SIMD3<Float>) -> Void)?

        init(onTapPoint: ((SIMD3<Float>) -> Void)?) {
            self.onTapPoint = onTapPoint
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let view = scnView else { return }
            let loc = g.location(in: view)
            let hits = view.hitTest(loc, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            if let hit = hits.first {
                let p = hit.worldCoordinates
                onTapPoint?(SIMD3<Float>(p.x, p.y, p.z))
            }
        }
    }
}

struct USDZSceneView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = UIColor(red: 0.04, green: 0.05, blue: 0.08, alpha: 1.0)
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        if let scene = try? SCNScene(url: url, options: nil) {
            view.scene = scene
        }
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {}
}
