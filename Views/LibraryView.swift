import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: ScanStore
    @EnvironmentObject private var settings: AppSettings

    @State private var searchText = ""
    @State private var selectedFilter: ScanKind? = nil

    private var filteredScans: [ScanRecord] {
        store.scans.filter { rec in
            let matchesKind = (selectedFilter == nil || rec.kind == selectedFilter)
            let matchesText = searchText.isEmpty || rec.name.localizedCaseInsensitiveContains(searchText)
            return matchesKind && matchesText
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Filter pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(label: "All", isSelected: selectedFilter == nil, color: StudioTheme.cyan) {
                            selectedFilter = nil
                        }
                        ForEach(ScanKind.allCases) { kind in
                            FilterChip(
                                label: kind.title,
                                isSelected: selectedFilter == kind,
                                color: StudioTheme.color(for: kind)
                            ) {
                                selectedFilter = (selectedFilter == kind) ? nil : kind
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }

                if filteredScans.isEmpty {
                    Spacer()
                    ContentUnavailableView {
                        Label("No Scans Yet", systemImage: "cube.transparent")
                    } description: {
                        Text("Capture a 3D mesh, point cloud, floor plan, or load sample scans to explore all pro viewers and exporters.")
                    } actions: {
                        Button("Load 3 Sample Scans") {
                            Task { await store.createDemoScans() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(filteredScans) { record in
                            NavigationLink {
                                ScanDetailView(record: record)
                            } label: {
                                ScanRow(record: record, unit: settings.unit)
                            }
                            .listRowBackground(StudioTheme.card)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                store.delete(record: filteredScans[idx])
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(StudioTheme.bg)
            .navigationTitle("Scan Library")
            .searchable(text: $searchText, prompt: "Search scans")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await store.createDemoScans() }
                        } label: {
                            Label("Add Sample Scans", systemImage: "wand.and.stars")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
    }
}

private struct FilterChip: View {
    let label: String
    let isSelected: Bool
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(isSelected ? .black : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isSelected ? color : StudioTheme.card, in: Capsule())
                .overlay(Capsule().stroke(StudioTheme.cardStroke, lineWidth: 1))
        }
    }
}

private struct ScanRow: View {
    let record: ScanRecord
    let unit: MeasurementUnit

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: record.kind.icon)
                .font(.title3.weight(.semibold))
                .foregroundStyle(StudioTheme.color(for: record.kind))
                .frame(width: 44, height: 44)
                .background(StudioTheme.color(for: record.kind).opacity(0.14), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                Text(record.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(summaryLine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(record.createdAt.formatted(date: .abbreviated, time: .shortened)) • \(record.formattedSize)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private var summaryLine: String {
        switch record.kind {
        case .object:
            return "Textured 3D USDZ Object"
        case .mesh:
            return "\(record.triangleCount) tris • \(record.vertexCount) verts • \(record.dimensionsSummary)"
        case .pointCloud:
            return "\(record.pointCount) pts • \(record.dimensionsSummary)"
        case .roomPlan:
            return "\(record.roomCount) room(s) • \(unit.formatArea(record.floorAreaSqM))"
        case .dataset:
            return "\(record.frameCount) RGB keyframes • transforms.json"
        }
    }
}
