import SwiftUI

struct FloorPlan2DView: View {
    let plan: FloorPlanData
    let unit: MeasurementUnit

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            StudioTheme.bg

            GeometryReader { geo in
                Canvas { ctx, size in
                    let b = plan.bounds
                    let spanX = max(b.maxX - b.minX, 1.0)
                    let spanY = max(b.maxY - b.minY, 1.0)
                    let pad: CGFloat = 56
                    let baseScale = min((size.width - pad * 2) / CGFloat(spanX), (size.height - pad * 2) / CGFloat(spanY)) * scale
                    let midX = (b.minX + b.maxX) * 0.5
                    let midY = (b.minY + b.maxY) * 0.5

                    func map(_ p: Vec2D) -> CGPoint {
                        CGPoint(
                            x: size.width * 0.5 + CGFloat(p.x - midX) * baseScale + offset.width,
                            y: size.height * 0.5 + CGFloat(p.y - midY) * baseScale + offset.height
                        )
                    }

                    // 1-meter blueprint grid
                    if baseScale >= 14 {
                        var gridPath = Path()
                        var gx = -20.0
                        while gx <= 20.0 {
                            let p0 = map(Vec2D(x: midX + gx, y: midY - 20))
                            let p1 = map(Vec2D(x: midX + gx, y: midY + 20))
                            gridPath.move(to: p0); gridPath.addLine(to: p1)
                            gx += 1.0
                        }
                        var gy = -20.0
                        while gy <= 20.0 {
                            let p0 = map(Vec2D(x: midX - 20, y: midY + gy))
                            let p1 = map(Vec2D(x: midX + 20, y: midY + gy))
                            gridPath.move(to: p0); gridPath.addLine(to: p1)
                            gy += 1.0
                        }
                        ctx.stroke(gridPath, with: .color(.white.opacity(0.06)), lineWidth: 1)
                    }

                    // Furniture objects
                    for obj in plan.objects {
                        let c = map(obj.center)
                        let w = CGFloat(max(obj.width, 0.25)) * baseScale
                        let d = CGFloat(max(obj.depth, 0.25)) * baseScale
                        ctx.drawLayer { layer in
                            layer.translateBy(x: c.x, y: c.y)
                            layer.rotate(by: .radians(obj.rotationRadians))
                            let rect = CGRect(x: -w / 2, y: -d / 2, width: w, height: d)
                            layer.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(StudioTheme.cyan.opacity(0.16)))
                            layer.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(StudioTheme.cyan.opacity(0.65)), lineWidth: 1.5)
                        }
                        ctx.draw(
                            Text(obj.category.capitalized)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85)),
                            at: c
                        )
                    }

                    // Walls
                    for wall in plan.walls {
                        let p0 = map(wall.start)
                        let p1 = map(wall.end)
                        var path = Path()
                        path.move(to: p0); path.addLine(to: p1)
                        ctx.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 5, lineCap: .round))

                        let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
                        ctx.draw(
                            Text(unit.formatLength(wall.length))
                                .font(.system(size: 10, weight: .bold).monospacedDigit())
                                .foregroundStyle(StudioTheme.amber),
                            at: CGPoint(x: mid.x, y: mid.y - 10)
                        )
                    }

                    // Doors
                    for door in plan.doors {
                        var p = Path()
                        p.move(to: map(door.start)); p.addLine(to: map(door.end))
                        ctx.stroke(p, with: .color(StudioTheme.amber), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    }

                    // Windows
                    for win in plan.windows {
                        var p = Path()
                        p.move(to: map(win.start)); p.addLine(to: map(win.end))
                        ctx.stroke(p, with: .color(StudioTheme.cyan), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    }
                }
                .gesture(
                    MagnificationGesture()
                        .onChanged { val in scale = max(0.5, min(6.0, lastScale * val)) }
                        .onEnded { _ in lastScale = scale }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { val in
                            offset = CGSize(width: lastOffset.width + val.translation.width, height: lastOffset.height + val.translation.height)
                        }
                        .onEnded { _ in lastOffset = offset }
                )
            }

            // Legend
            HStack(spacing: 12) {
                legendDot(.white, "Wall")
                legendDot(StudioTheme.amber, "Door")
                legendDot(StudioTheme.cyan, "Window")
                Spacer()
                Text("Grid: 1m")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
            .padding(12)
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.white)
        }
    }
}
