import SwiftUI

/// Minimalist reactive audio energy bar visualizer.
struct AudioWaveformView: View {
    let levels: [Float]
    let isActive: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule(style: .continuous)
                    .fill(barColor(for: level))
                    .frame(width: 3, height: barHeight(for: level))
                    .animation(.easeOut(duration: 0.18), value: level)
            }
        }
        .frame(height: 36)
    }

    private func barHeight(for level: Float) -> CGFloat {
        let normalized = isActive ? CGFloat(max(0.08, min(1.0, level))) : 0.1
        return 4 + normalized * 30
    }

    private func barColor(for level: Float) -> Color {
        guard isActive else { return VulpesTheme.border }
        return level > 0.25 ? VulpesTheme.accent : VulpesTheme.accentHighlight.opacity(0.55)
    }
}
