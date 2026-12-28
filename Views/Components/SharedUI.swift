import SwiftUI
import UIKit

enum StudioTheme {
    static let bg = Color(red: 0.04, green: 0.05, blue: 0.08)
    static let card = Color(red: 0.09, green: 0.11, blue: 0.16)
    static let cardStroke = Color.white.opacity(0.08)
    static let cyan = Color(red: 0.08, green: 0.80, blue: 0.96)
    static let emerald = Color(red: 0.22, green: 0.88, blue: 0.62)
    static let amber = Color(red: 1.00, green: 0.75, blue: 0.22)
    static let violet = Color(red: 0.64, green: 0.48, blue: 1.00)
    static let coral = Color(red: 1.00, green: 0.40, blue: 0.40)
    static let pink = Color(red: 1.00, green: 0.36, blue: 0.66)

    static func color(for kind: ScanKind) -> Color {
        switch kind {
        case .object: return pink
        case .mesh: return cyan
        case .pointCloud: return emerald
        case .roomPlan: return amber
        case .dataset: return violet
        }
    }
}

struct HUDBadge: View {
    let icon: String
    let text: String
    var color: Color = StudioTheme.cyan

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(color)
            Text(text)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
    }
}

struct MetricPill: View {
    let title: String
    let value: String
    var color: Color = StudioTheme.cyan

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.bold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct UnsupportedHardwareBanner: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "sensor.tag.radiowaves.forward")
                .font(.system(size: 38))
                .foregroundStyle(StudioTheme.amber)
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
        .padding(24)
        .background(StudioTheme.card, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(StudioTheme.cardStroke, lineWidth: 1))
        .padding()
    }
}
