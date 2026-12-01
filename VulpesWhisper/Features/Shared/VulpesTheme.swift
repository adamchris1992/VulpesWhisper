import SwiftUI

/// VulpesWhisper obsidian & fox-amber design tokens.
enum VulpesTheme {
    static let canvas = Color(hex: 0x09090B)
    static let card = Color(hex: 0x121216)
    static let border = Color(hex: 0x222228)
    static let pill = Color(hex: 0x1A1A22)

    static let accent = Color(hex: 0xF97316)
    static let accentHighlight = Color(hex: 0xFB923C)

    static let textPrimary = Color(hex: 0xF4F4F5)
    static let textMuted = Color(hex: 0x71717A)
    static let textSecondary = Color(hex: 0xA1A1AA)

    static let statusReady = Color(hex: 0x22C55E)
    static let statusWarning = Color(hex: 0xF59E0B)
    static let statusError = Color(hex: 0xEF4444)
}

extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

struct VulpesCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(VulpesTheme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(VulpesTheme.border, lineWidth: 1)
            )
    }
}

extension View {
    func vulpesCard(cornerRadius: CGFloat = 16) -> some View {
        modifier(VulpesCardModifier(cornerRadius: cornerRadius))
    }
}

/// Minimal floating toast banner for copy confirmation and status updates.
struct ToastBanner: View {
    let message: String
    let systemImage: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(VulpesTheme.accent)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(VulpesTheme.textPrimary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            Capsule(style: .continuous)
                .fill(VulpesTheme.pill)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(VulpesTheme.border, lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
    }
}
