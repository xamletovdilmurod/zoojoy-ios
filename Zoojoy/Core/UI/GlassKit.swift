import SwiftUI
import UIKit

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

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            // Genuine iOS 26 Liquid Glass.
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(shape.fill(fill))
                .overlay(shape.strokeBorder(GlassKit.rim, lineWidth: 0.75))
                .clipShape(shape)
                .shadow(color: GlassKit.shadow, radius: 12, x: 0, y: 6)
        }
    }
}

/// A lighter glass surface for list rows / inline chips: same material
/// and rim but a tighter radius and no heavy shadow, so rows read as
/// glass without the page looking cluttered.
private struct GlassRowModifier: ViewModifier {
    var cornerRadius: CGFloat = 14

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(shape.fill(.ultraThinMaterial))
                .overlay(shape.strokeBorder(GlassKit.rim, lineWidth: 0.6))
                .clipShape(shape)
        }
    }
}

/// A full-bleed glass backing for pinned bars (the chat composer, the
/// reply/edit strips): edge-to-edge Liquid Glass on iOS 26, a thin
/// translucent material otherwise — so chat content shows THROUGH it
/// instead of sitting on an opaque panel. No corners or shadow since it
/// spans the full width against the screen edge.
private struct ChatBarGlassModifier: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: Rectangle())
        } else {
            content.background(.ultraThinMaterial)
        }
    }
}

extension View {
    /// Full-width liquid-glass backing for the pinned chat composer + its
    /// reply/edit strips, so the conversation is visible behind them.
    func chatBarGlass() -> some View {
        modifier(ChatBarGlassModifier())
    }

    /// Liquid-glass fill clipped to an arbitrary shape (a circle button, a
    /// capsule input). iOS 26 Liquid Glass, a translucent material below — no
    /// border line, so the element reads as a separated floating glass shape
    /// over the chat (Telegram iOS 26 composer/header style).
    @ViewBuilder
    func liquidGlass(_ shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
    }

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
                ? [Color(hex: 0x17212B), Color(hex: 0x0E1621)]
                : [Color(hex: 0xF4F1EA), Color(hex: 0xEAE6DC)],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}

/// Telegram-night palette. iOS dark resolves the system page colors to pure
/// black (#000), which reads as a harsh void next to Telegram's soft dark
/// blue-grey. These dynamic colors return the EXACT system color in LIGHT
/// mode (so light is untouched) and a Telegram-like blue-grey family in DARK
/// mode, preserving the base→elevated lightness hierarchy. Tune the dark
/// values here in one place; the whole app reads from these.
extension Color {
    private static func zjDynamic(dark: UIColor, light: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
    /// base page background — replaces .systemBackground
    static let zjBackground = zjDynamic(
        dark: UIColor(red: 0.090, green: 0.129, blue: 0.169, alpha: 1),   // #17212B
        light: .systemBackground)
    /// grouped page base — replaces .systemGroupedBackground. Same DARK value
    /// as zjBackground on purpose: iOS resolves systemBackground and
    /// systemGroupedBackground to the same colour in dark, so a "base" surface
    /// (e.g. the home search band) and a "grouped" page must match or one
    /// visibly stands out. (Light keeps the distinct system grouped colour.)
    static let zjGroupedBackground = zjDynamic(
        dark: UIColor(red: 0.090, green: 0.129, blue: 0.169, alpha: 1),   // #17212B (matches zjBackground)
        light: .systemGroupedBackground)
    /// elevated surface (cards, bubbles) — replaces .secondarySystemBackground
    static let zjElevated = zjDynamic(
        dark: UIColor(red: 0.137, green: 0.180, blue: 0.235, alpha: 1),   // #232E3C
        light: .secondarySystemBackground)
    /// rows on grouped pages — replaces .secondarySystemGroupedBackground
    static let zjGroupedElevated = zjDynamic(
        dark: UIColor(red: 0.114, green: 0.153, blue: 0.204, alpha: 1),   // #1D2734
        light: .secondarySystemGroupedBackground)
    /// tertiary fills — replaces .tertiarySystemBackground
    static let zjTertiary = zjDynamic(
        dark: UIColor(red: 0.169, green: 0.220, blue: 0.282, alpha: 1),   // #2B3848
        light: .tertiarySystemBackground)
}

extension View {
    /// Telegram-night page background, applied directly to a screen's root.
    /// Hides the opaque scroll/List background (so the system pure-black no
    /// longer shows) and paints the dynamic `zjGroupedBackground` behind —
    /// which resolves to the soft dark blue-grey in dark mode and the normal
    /// system grouped colour in light mode, so NO fragile colorScheme read is
    /// needed and light mode stays correct. This is the proven pattern the
    /// Profile / More screens already use, generalised.
    func zjScreen() -> some View {
        self
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.zjGroupedBackground.ignoresSafeArea())
    }

    /// Per-row background for `.plain` List rows — clears the opaque system row
    /// fill so the navy page shows through. THE reason `.plain` lists stayed
    /// pure-black: scrollContentBackground only clears the List's own backdrop,
    /// not the per-row cell fills, and on `.plain` those rows are full-bleed.
    /// (Grouped/Form rows are left alone so their elevated cards keep contrast.)
    func zjRow() -> some View {
        listRowBackground(Color.clear)
    }
}
