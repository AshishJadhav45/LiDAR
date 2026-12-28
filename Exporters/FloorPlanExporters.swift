import Foundation
import UIKit

enum FloorPlanExporters {
    // MARK: - AutoCAD ASCII DXF Exporter (Walls, Doors, Windows, Furniture, Labels)
    static func writeDXF(plan: FloorPlanData, unit: MeasurementUnit, to url: URL) throws {
        var out = String()
        out += "0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n6\n0\nENDSEC\n" // 6 = meters
        out += "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n"
        let layers: [(String, Int)] = [
            ("WALLS", 7),
            ("DOORS", 30),
            ("WINDOWS", 4),
            ("OPENINGS", 5),
            ("FURNITURE", 3),
            ("LABELS", 2)
        ]
        for (name, color) in layers {
            out += "0\nLAYER\n2\n\(name)\n70\n0\n62\n\(color)\n6\nCONTINUOUS\n"
        }
        out += "0\nENDTAB\n0\nENDSEC\n"
        out += "0\nSECTION\n2\nENTITIES\n"

        func addLine(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, layer: String) {
            out += "0\nLINE\n8\n\(layer)\n"
            out += String(format: "10\n%.4f\n20\n%.4f\n30\n0.0\n", x1, -y1)
            out += String(format: "11\n%.4f\n21\n%.4f\n31\n0.0\n", x2, -y2)
        }

        func addText(_ x: Double, _ y: Double, text: String, height: Double = 0.14, layer: String = "LABELS") {
            out += "0\nTEXT\n8\n\(layer)\n"
            out += String(format: "10\n%.4f\n20\n%.4f\n30\n0.0\n40\n%.3f\n1\n%@\n", x, -y, height, text)
        }

        for el in plan.walls {
            addLine(el.start.x, el.start.y, el.end.x, el.end.y, layer: "WALLS")
            let midX = (el.start.x + el.end.x) * 0.5
            let midY = (el.start.y + el.end.y) * 0.5
            addText(midX, midY, text: unit.formatLength(el.length), height: 0.12)
        }

        for el in plan.doors {
            addLine(el.start.x, el.start.y, el.end.x, el.end.y, layer: "DOORS")
        }

        for el in plan.windows {
            addLine(el.start.x, el.start.y, el.end.x, el.end.y, layer: "WINDOWS")
        }

        for el in plan.openings {
            addLine(el.start.x, el.start.y, el.end.x, el.end.y, layer: "OPENINGS")
        }

        for obj in plan.objects {
            let hw = max(obj.width, 0.2) * 0.5
            let hd = max(obj.depth, 0.2) * 0.5
            let c = cos(obj.rotationRadians)
            let s = sin(obj.rotationRadians)
            let local: [(Double, Double)] = [(-hw, -hd), (hw, -hd), (hw, hd), (-hw, hd)]
            let world = local.map { (lx, ly) in
                (obj.center.x + lx * c - ly * s, obj.center.y + lx * s + ly * c)
            }
            for i in 0..<4 {
                let p0 = world[i]
                let p1 = world[(i + 1) % 4]
                addLine(p0.0, p0.1, p1.0, p1.1, layer: "FURNITURE")
            }
            addText(obj.center.x, obj.center.y, text: obj.category.capitalized, height: 0.10, layer: "LABELS")
        }

        out += "0\nENDSEC\n0\nEOF\n"
        try out.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: - Printable PDF Floor Plan Blueprint Report
    static func writePDF(plan: FloorPlanData, unit: MeasurementUnit, to url: URL) throws {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792) // US Letter
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        let data = renderer.pdfData { context in
            context.beginPage()
            let ctx = context.cgContext

            // Header
            let titleAttr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                .foregroundColor: UIColor.black
            ]
            let subAttr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 11, weight: .regular),
                .foregroundColor: UIColor.darkGray
            ]
            plan.name.draw(at: CGPoint(x: 36, y: 32), withAttributes: titleAttr)

            let dateStr = DateFormatter.localizedString(from: plan.createdAt, dateStyle: .medium, timeStyle: .short)
            let subtitle = "LidarStudio Pro Floor Plan  •  \(dateStr)  •  Area: \(unit.formatArea(plan.estimatedAreaSqM))  •  Perimeter: \(unit.formatLength(plan.estimatedPerimeterM))"
            subtitle.draw(at: CGPoint(x: 36, y: 60), withAttributes: subAttr)

            // Blueprint Frame
            let frame = CGRect(x: 36, y: 92, width: 540, height: 470)
            ctx.setFillColor(UIColor(white: 0.97, alpha: 1).cgColor)
            ctx.fill(frame)
            ctx.setStrokeColor(UIColor(white: 0.80, alpha: 1).cgColor)
            ctx.setLineWidth(1.0)
            ctx.stroke(frame)

            // Compute scale
            let b = plan.bounds
            let spanX = max(b.maxX - b.minX, 1.0)
            let spanY = max(b.maxY - b.minY, 1.0)
            let pad: CGFloat = 52
            let scale = min((frame.width - pad * 2) / CGFloat(spanX), (frame.height - pad * 2) / CGFloat(spanY))
            let midX = (b.minX + b.maxX) * 0.5
            let midY = (b.minY + b.maxY) * 0.5

            func map(_ p: Vec2D) -> CGPoint {
                CGPoint(
                    x: frame.midX + CGFloat(p.x - midX) * scale,
                    y: frame.midY + CGFloat(p.y - midY) * scale
                )
            }

            // Grid lines
            ctx.setStrokeColor(UIColor(white: 0.90, alpha: 1).cgColor)
            ctx.setLineWidth(0.5)
            let step = scale // 1 meter grid
            if step >= 12 {
                var gx = frame.midX.truncatingRemainder(dividingBy: step)
                while gx < frame.maxX {
                    if gx > frame.minX {
                        ctx.move(to: CGPoint(x: gx, y: frame.minY))
                        ctx.addLine(to: CGPoint(x: gx, y: frame.maxY))
                    }
                    gx += step
                }
                var gy = frame.midY.truncatingRemainder(dividingBy: step)
                while gy < frame.maxY {
                    if gy > frame.minY {
                        ctx.move(to: CGPoint(x: frame.minX, y: gy))
                        ctx.addLine(to: CGPoint(x: frame.maxX, y: gy))
                    }
                    gy += step
                }
                ctx.strokePath()
            }

            // Furniture
            for obj in plan.objects {
                let c = map(obj.center)
                let w = CGFloat(max(obj.width, 0.25)) * scale
                let d = CGFloat(max(obj.depth, 0.25)) * scale
                ctx.saveGState()
                ctx.translateBy(x: c.x, y: c.y)
                ctx.rotate(by: CGFloat(obj.rotationRadians))
                let r = CGRect(x: -w / 2, y: -d / 2, width: w, height: d)
                ctx.setFillColor(UIColor.systemTeal.withAlphaComponent(0.18).cgColor)
                ctx.fill(r)
                ctx.setStrokeColor(UIColor.systemTeal.withAlphaComponent(0.8).cgColor)
                ctx.setLineWidth(1.2)
                ctx.stroke(r)
                ctx.restoreGState()

                let lbl = obj.category.capitalized as NSString
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 8.5, weight: .semibold),
                    .foregroundColor: UIColor(white: 0.15, alpha: 1)
                ]
                let sz = lbl.size(withAttributes: attrs)
                lbl.draw(at: CGPoint(x: c.x - sz.width / 2, y: c.y - sz.height / 2), withAttributes: attrs)
            }

            // Walls
            ctx.setStrokeColor(UIColor.black.cgColor)
            ctx.setLineCap(.square)
            ctx.setLineWidth(4.5)
            for wall in plan.walls {
                let p0 = map(wall.start)
                let p1 = map(wall.end)
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()

                let mid = CGPoint(x: (p0.x + p1.x) * 0.5, y: (p0.y + p1.y) * 0.5)
                let text = unit.formatLength(wall.length) as NSString
                let attr: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold),
                    .foregroundColor: UIColor.systemBlue,
                    .backgroundColor: UIColor.white.withAlphaComponent(0.88)
                ]
                let sz = text.size(withAttributes: attr)
                text.draw(at: CGPoint(x: mid.x - sz.width / 2, y: mid.y - sz.height / 2), withAttributes: attr)
            }

            // Doors
            ctx.setStrokeColor(UIColor.systemOrange.cgColor)
            ctx.setLineWidth(4.0)
            for door in plan.doors {
                ctx.move(to: map(door.start))
                ctx.addLine(to: map(door.end))
                ctx.strokePath()
            }

            // Windows
            ctx.setStrokeColor(UIColor.systemCyan.cgColor)
            ctx.setLineWidth(4.0)
            for win in plan.windows {
                ctx.move(to: map(win.start))
                ctx.addLine(to: map(win.end))
                ctx.strokePath()
            }

            // Summary Table
            let summaryTop: CGFloat = 582
            let summaryTitle: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13, weight: .bold),
                .foregroundColor: UIColor.black
            ]
            "Room Summary & Inventory".draw(at: CGPoint(x: 36, y: summaryTop), withAttributes: summaryTitle)

            let rows = [
                "Walls Detected: \(plan.walls.count)",
                "Doors: \(plan.doors.count)",
                "Windows: \(plan.windows.count)",
                "Openings: \(plan.openings.count)",
                "Objects / Furniture: \(plan.objects.count)",
                "Estimated Floor Area: \(unit.formatArea(plan.estimatedAreaSqM))",
                "Estimated Perimeter: \(unit.formatLength(plan.estimatedPerimeterM))",
                "Grid Scale: 1 square = 1.0 m"
            ]
            let rowAttr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: UIColor.darkGray
            ]
            for (i, row) in rows.enumerated() {
                let col = i / 4
                let r = i % 4
                row.draw(at: CGPoint(x: 36 + CGFloat(col) * 265, y: summaryTop + 26 + CGFloat(r) * 18), withAttributes: rowAttr)
            }

            // Footer
            let footAttr: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 9),
                .foregroundColor: UIColor.gray
            ]
            "Generated on-device by LidarStudio Pro • iPhone LiDAR + Apple RoomPlan".draw(at: CGPoint(x: 36, y: 750), withAttributes: footAttr)
        }
        try data.write(to: url, options: .atomic)
    }
}
