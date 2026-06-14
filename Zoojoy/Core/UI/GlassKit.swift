import SwiftUI

/// Reusable "liquid glass" chrome built from system materials so it
/// compiles on the iOS 17 SDK (no iOS 26 `.glassEffect`). Materials are
/// available from iOS 15 and adapt automatically to light/dark mode.
enum GlassKit {
    /// Hairline highlight that gives a glass surface its rim of light.
    static let rim = Color.white.opacity(0.18)
    /// Soft contact shadow under a floating glass surface.
    static let shadow = Color.black.opacity(0.12)
}

/// A glassy card backing: ultra-thin material fill, continuous rounded
/// corners, a faint white-opacity rim and a soft drop shadow. Tasteful
/// enough to stack many of them without the screen feeling heavy.
private struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20
    var fill: Material = .ultraThinMaterial

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(GlassKit.rim, lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .shadow(color: GlassKit.shadow, radius: 12, x: 0, y: 6)
    }
}

/// A lighter glass surface for list rows / inline chips: same material
/// and rim but a tighter radius and no heavy shadow, so rows read as
/// glass without the page looking cluttered.
private struct GlassRowModifier: ViewModifier {
    var cornerRadius: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(GlassKit.rim, lineWidth: 0.6)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    /// Glass card backing (fill + rim + soft shadow + continuous corners).
    func glassCard(cornerRadius: CGFloat = 20, fill: Material = .ultraThinMaterial) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius, fill: fill))
    }

    /// Lighter glass backing for inline rows / chips (no heavy shadow).
    func glassRow(cornerRadius: CGFloat = 14) -> some View {
        modifier(GlassRowModifier(cornerRadius: cornerRadius))
    }

    /// Make a `List` read as liquid glass: clear scroll background so the
    /// page tint shows through, plain row backgrounds, and insets that let
    /// each section breathe. Pair with `.glassSection()` on rows.
    @ViewBuilder
    func glassListChrome() -> some View {
        self
            .scrollContentBackground(.hidden)
            .listRowSpacing(8)
    }
}

/// A subtle full-screen backdrop the glass surfaces float over. A faint
/// vertical gradient gives the materials something to refract, in both
/// light and dark mode, without committing to a brand color wash.
struct GlassBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(
            colors: scheme == .dark
                ? [Color(hex: 0x1A1A1F), Color(hex: 0x0E0E12)]
                : [Color(hex: 0xF4F1EA), Color(hex: 0xEAE6DC)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}
