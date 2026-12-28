import SwiftUI
import simd
#if canImport(RoomPlan)
import RoomPlan
#endif

@MainActor
final class RoomPlanCoordinator: NSObject, ObservableObject, NSCoding {
    @Published var isCapturing = false
    @Published var statusMessage = "Slowly sweep walls, doors, windows, and furniture"
    @Published var capturedPlan: FloorPlanData?
    @Published var exportedUSDZURL: URL?
    @Published var roomBatchCount = 0

    override init() {
        super.init()
    }

    required init?(coder: NSCoder) {
        super.init()
    }

    func encode(with coder: NSCoder) {}

    #if canImport(RoomPlan)
    fileprivate var captureView: RoomCaptureView?
    fileprivate var capturedRooms: [CapturedRoom] = []
    #endif

    func startSession() {
        #if canImport(RoomPlan)
        guard RoomCaptureSession.isSupported else {
            statusMessage = "RoomPlan requires a LiDAR-equipped iPhone Pro."
            return
        }
        var config = RoomCaptureSession.Configuration()
        config.isCoachingEnabled = true
        captureView?.captureSession.run(configuration: config)
        isCapturing = true
        statusMessage = "Scanning room..."
        #else
        statusMessage = "RoomPlan framework unavailable."
        #endif
    }

    func finishCurrentRoom() {
        #if canImport(RoomPlan)
        captureView?.captureSession.stop(pauseARSession: false)
        isCapturing = false
        statusMessage = "Processing parametric room..."
        #endif
    }

    func resetAllRooms() {
        #if canImport(RoomPlan)
        capturedRooms.removeAll()
        roomBatchCount = 0
        capturedPlan = nil
        exportedUSDZURL = nil
        startSession()
        #endif
    }

    #if canImport(RoomPlan)
    func handleCompletedRoom(_ room: CapturedRoom) {
        capturedRooms.append(room)
        roomBatchCount = capturedRooms.count

        let usdzTemp = FileManager.default.temporaryDirectory.appendingPathComponent("room_\(UUID().uuidString).usdz")
        do {
            try room.export(to: usdzTemp, exportOptions: .parametric)
            exportedUSDZURL = usdzTemp
        } catch {
            // Non-fatal; floorplan JSON still works
        }

        if capturedRooms.count > 1 {
            Task {
                let builder = StructureBuilder(options: [.beautifyObjects])
                if let structure = try? await builder.capturedStructure(from: capturedRooms) {
                    let plan = Self.extractFloorPlan(from: structure, name: "Multi-Room Scan (\(capturedRooms.count) Rooms)")
                    await MainActor.run {
                        self.capturedPlan = plan
                        self.statusMessage = "Stitched \(self.capturedRooms.count) rooms!"
                    }
                    let mergedUSDZ = FileManager.default.temporaryDirectory.appendingPathComponent("structure_\(UUID().uuidString).usdz")
                    if (try? structure.export(to: mergedUSDZ, exportOptions: .parametric)) != nil {
                        await MainActor.run { self.exportedUSDZURL = mergedUSDZ }
                    }
                } else {
                    let plan = Self.extractFloorPlan(from: room, name: "Room Scan")
                    await MainActor.run { self.capturedPlan = plan }
                }
            }
        } else {
            capturedPlan = Self.extractFloorPlan(from: room, name: "Room Scan")
            statusMessage = "Room ready — save or add another room"
        }
    }

    private static func extractFloorPlan(from room: CapturedRoom, name: String) -> FloorPlanData {
        var elements: [FloorPlanElement] = []
        elements.append(contentsOf: convertSurfaces(room.walls, type: .wall, label: "wall"))
        elements.append(contentsOf: convertSurfaces(room.doors, type: .door, label: "door"))
        elements.append(contentsOf: convertSurfaces(room.windows, type: .window, label: "window"))
        elements.append(contentsOf: convertSurfaces(room.openings, type: .opening, label: "opening"))
        elements.append(contentsOf: convertObjects(room.objects))
        return finalizePlan(name: name, elements: elements, roomCount: 1)
    }

    private static func extractFloorPlan(from structure: CapturedStructure, name: String) -> FloorPlanData {
        var elements: [FloorPlanElement] = []
        elements.append(contentsOf: convertSurfaces(structure.walls, type: .wall, label: "wall"))
        elements.append(contentsOf: convertSurfaces(structure.doors, type: .door, label: "door"))
        elements.append(contentsOf: convertSurfaces(structure.windows, type: .window, label: "window"))
        elements.append(contentsOf: convertSurfaces(structure.openings, type: .opening, label: "opening"))
        elements.append(contentsOf: convertObjects(structure.objects))
        return finalizePlan(name: name, elements: elements, roomCount: max(1, structure.rooms.count))
    }

    private static func convertSurfaces(_ surfaces: [CapturedRoom.Surface], type: FloorPlanElement.ElementType, label: String) -> [FloorPlanElement] {
        surfaces.map { s in
            let t = s.transform
            let center = Vec2D(x: Double(t.columns.3.x), y: Double(t.columns.3.z))
            let rightX = Double(t.columns.0.x)
            let rightZ = Double(t.columns.0.z)
            let halfW = Double(s.dimensions.x) * 0.5
            let start = Vec2D(x: center.x - rightX * halfW, y: center.y - rightZ * halfW)
            let end = Vec2D(x: center.x + rightX * halfW, y: center.y + rightZ * halfW)
            let rot = atan2(rightZ, rightX)
            return FloorPlanElement(
                type: type,
                category: label,
                start: start,
                end: end,
                width: Double(s.dimensions.x),
                height: Double(s.dimensions.y),
                depth: Double(s.dimensions.z),
                center: center,
                rotationRadians: rot
            )
        }
    }

    private static func convertObjects(_ objects: [CapturedRoom.Object]) -> [FloorPlanElement] {
        objects.map { o in
            let t = o.transform
            let center = Vec2D(x: Double(t.columns.3.x), y: Double(t.columns.3.z))
            let rot = atan2(Double(t.columns.0.z), Double(t.columns.0.x))
            return FloorPlanElement(
                type: .object,
                category: "\(o.category)",
                start: center,
                end: center,
                width: Double(o.dimensions.x),
                height: Double(o.dimensions.y),
                depth: Double(o.dimensions.z),
                center: center,
                rotationRadians: rot
            )
        }
    }

    private static func finalizePlan(name: String, elements: [FloorPlanElement], roomCount: Int) -> FloorPlanData {
        let walls = elements.filter { $0.type == .wall }
        let perimeter = walls.reduce(0.0) { $0 + $1.length }
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        for w in walls {
            minX = min(minX, w.start.x, w.end.x)
            maxX = max(maxX, w.start.x, w.end.x)
            minY = min(minY, w.start.y, w.end.y)
            maxY = max(maxY, w.start.y, w.end.y)
        }
        let area = (minX < maxX && minY < maxY) ? (maxX - minX) * (maxY - minY) * 0.85 : 0
        return FloorPlanData(
            name: name,
            createdAt: Date(),
            elements: elements,
            estimatedAreaSqM: area,
            estimatedPerimeterM: perimeter,
            roomCount: roomCount
        )
    }
    #endif
}

#if canImport(RoomPlan)
extension RoomPlanCoordinator: RoomCaptureViewDelegate {
    nonisolated func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        true
    }

    nonisolated func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        Task { @MainActor in
            if let error {
                self.statusMessage = "Scan error: \(error.localizedDescription)"
                return
            }
            self.handleCompletedRoom(processedResult)
        }
    }
}
#endif

struct RoomCaptureRepresentable: UIViewRepresentable {
    @ObservedObject var coordinator: RoomPlanCoordinator

    func makeUIView(context: Context) -> UIView {
        #if canImport(RoomPlan)
        let view = RoomCaptureView(frame: .zero)
        view.delegate = coordinator
        coordinator.captureView = view
        return view
        #else
        let fallback = UIView()
        fallback.backgroundColor = .black
        return fallback
        #endif
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct RoomPlanScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ScanStore
    @EnvironmentObject private var settings: AppSettings
    @StateObject private var coordinator = RoomPlanCoordinator()
    @State private var showSaveSheet = false
    @State private var scanName = "Room Plan"

    var body: some View {
        ZStack {
            RoomCaptureRepresentable(coordinator: coordinator)
                .ignoresSafeArea()

            VStack {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                    HUDBadge(
                        icon: "square.split.bottomrightquarter",
                        text: coordinator.roomBatchCount > 0 ? "\(coordinator.roomBatchCount) Room(s)" : "RoomPlan"
                    )
                }
                .padding()

                Text(coordinator.statusMessage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.6), in: Capsule())

                Spacer()

                HStack(spacing: 16) {
                    if coordinator.capturedPlan != nil {
                        Button {
                            coordinator.startSession()
                        } label: {
                            Label("Add Room", systemImage: "plus.square.on.square")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(.ultraThinMaterial, in: Capsule())
                        }

                        Button {
                            scanName = "Floor Plan \(store.scans.count + 1)"
                            showSaveSheet = true
                        } label: {
                            Label("Save Plan", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                                .background(StudioTheme.amber, in: Capsule())
                        }
                    } else {
                        Button {
                            coordinator.finishCurrentRoom()
                        } label: {
                            Label("Finish Room", systemImage: "stop.circle.fill")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .padding(.horizontal, 24)
                                .padding(.vertical, 14)
                                .background(StudioTheme.cyan, in: Capsule())
                        }
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .onAppear { coordinator.startSession() }
        .alert("Save Floor Plan", isPresented: $showSaveSheet) {
            TextField("Scan Name", text: $scanName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                if let plan = coordinator.capturedPlan {
                    var renamed = plan
                    renamed.name = scanName
                    _ = try? store.saveRoomPlanScan(name: scanName, plan: renamed, usdzSourceURL: coordinator.exportedUSDZURL)
                    settings.impact(.medium)
                    dismiss()
                }
            }
        }
    }
}
