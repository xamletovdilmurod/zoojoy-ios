import SwiftUI
import UIKit

/// Polished app-entrance animation shown while `AuthStore` validates the
/// stored session. A coral→violet glass backdrop, the paw/Z mark springing in
/// with a soft halo and a light sweep, then the wordmark and a slim progress
/// hint fading up. Kept lightweight so it paints on the first frame, before
/// the session check finishes. The crossfade/scale handoff into the real app
/// lives in `RootView`, so this view only owns the entrance — never the timing
/// of the switch itself.
///
/// Honours Reduce Motion: the spring/sweep/breathing are dropped and the mark
/// simply fades in, so the screen never feels busy for motion-sensitive users.
struct LaunchView: View {
    /// Brand coral, matching the asset-catalog AccentColor (1.0, 0.42, 0.42).
    private static let coral = Color(hex: 0xFF6B6B)
    private static let coralDeep = Color(hex: 0xE8553F)
    /// Brand violet (#7C5CFC) — the second half of the coral→violet identity.
    private static let violet = Color(hex: 0x7C5CFC)

    /// Optional status line shown under the wordmark (e.g. a boot error).
    var message: String? = nil
    /// When true, the progress spinner is replaced by the status line + a
    /// brand-styled Retry button (the boot loader hit a transient failure).
    var isError: Bool = false
    /// Invoked by the Retry button; nil hides it.
    var onRetry: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Drives the staged entrance. Toggled once on appear so the spring runs
    /// exactly one time per launch.
    @State private var entered = false
    /// Gentle, continuous halo breathing behind the mark.
    @State private var pulse = false
    /// One-shot light sweep that travels across the mark just after it lands.
    @State private var sweep = false

    /// True when a brand image asset is bundled; otherwise we draw the mark.
    private static let hasLogoAsset = UIImage(named: "iconsupport") != nil

    var body: some View {
        ZStack {
            LaunchBackdrop()

            VStack(spacing: 22) {
                logo
                wordmark
            }
            .padding(36)

            progress
        }
        .onAppear { runEntrance() }
    }

    private func runEntrance() {
        if reduceMotion {
            // No spring, no sweep, no breathing — just a calm fade-in.
            withAnimation(.easeInOut(duration: 0.4)) { entered = true }
            return
        }
        withAnimation(.spring(response: 0.7, dampingFraction: 0.62)) {
            entered = true
        }
        withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
            pulse = true
        }
        // Let the mark settle, then run a single light sweep across it.
        withAnimation(.easeInOut(duration: 0.9).delay(0.45)) {
            sweep = true
        }
    }

    // MARK: - Mark

    private var logo: some View {
        ZStack {
            // Soft breathing halo so the mark reads as alive, not static.
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Self.coral.opacity(0.35), Self.violet.opacity(0.12), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: 96
                    )
                )
                .frame(width: 188, height: 188)
                .scaleEffect(pulse ? 1.06 : 0.92)
                .opacity(entered ? 1 : 0)

            if let gif = Self.bootGIFURL {
                // Branded animated boot mark — the bundled GIF, rendered
                // (and looping) via the app's GIF engine, centered in the halo.
                AnimatedImage(url: gif, contentMode: .fit)
                    .frame(width: 200, height: 200)
                    .scaleEffect(entered ? 1 : 0.7)
                    .opacity(entered ? 1 : 0)
            } else {
                // Thin glass ring that gives the coin a rim of light.
                Circle()
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    .background(Circle().fill(.ultraThinMaterial))
                    .frame(width: 124, height: 124)
                    .shadow(color: Self.coral.opacity(0.30), radius: 18, x: 0, y: 10)
                    .scaleEffect(entered ? 1 : 0.6)
                    .opacity(entered ? 1 : 0)

                mark
                    .scaleEffect(entered ? 1 : 0.4)
                    .opacity(entered ? 1 : 0)
                    .rotationEffect(.degrees(entered || reduceMotion ? 0 : -12))
                    .overlay { sweepHighlight }
                    .mask {
                        if Self.hasLogoAsset {
                            RoundedRectangle(cornerRadius: 26, style: .continuous)
                                .frame(width: 84, height: 84)
                        } else {
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 56, weight: .semibold))
                        }
                    }
            }
        }
    }

    /// The bundled boot animation (Resources/launch.gif), if present.
    private static let bootGIFURL = Bundle.main.url(forResource: "launch", withExtension: "gif")

    /// Brand art if bundled, else the drawn coral→violet paw mark.
    @ViewBuilder
    private var mark: some View {
        if Self.hasLogoAsset {
            Image("iconsupport")
                .resizable()
                .scaledToFit()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        } else {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Self.coral, Self.violet],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }

    /// A single diagonal band of light that sweeps across the mark once,
    /// masked to the glyph above. Skipped entirely under Reduce Motion.
    @ViewBuilder
    private var sweepHighlight: some View {
        if !reduceMotion {
            LinearGradient(
                colors: [.clear, Color.white.opacity(0.55), .clear],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(width: 60)
            .rotationEffect(.degrees(22))
            .offset(x: sweep ? 90 : -90)
            .blendMode(.plusLighter)
            .opacity(entered ? 1 : 0)
        }
    }

    private var wordmark: some View {
        Text("Zoojoy")
            .font(.system(size: 30, weight: .bold, design: .rounded))
            .foregroundStyle(.primary)
            .opacity(entered ? 1 : 0)
            .offset(y: entered || reduceMotion ? 0 : 12)
    }

    // MARK: - Progress hint / boot-error footer

    private var progress: some View {
        VStack(spacing: 14) {
            Spacer()
            if isError {
                errorFooter
            } else {
                ProgressView()
                    .controlSize(.regular)
                    .tint(Self.coral)
                    .opacity(entered ? 0.85 : 0)
            }
        }
        .padding(.bottom, 56)
        .padding(.horizontal, 32)
        .ignoresSafeArea(edges: .top)
    }

    /// Shown in place of the spinner on a transient boot failure: a short
    /// status line and a brand-styled Retry button. Reduce-motion safe — it
    /// just fades in with the rest of the entrance (no spring/sweep here).
    @ViewBuilder
    private var errorFooter: some View {
        Text(message ?? "Не удалось загрузить данные.")
            .font(.system(size: 15, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

        if let onRetry {
            Button(action: onRetry) {
                Text("Повторить")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 34)
                    .background(
                        Capsule().fill(
                            LinearGradient(
                                colors: [Self.coral, Self.coralDeep],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    )
                    .shadow(color: Self.coral.opacity(0.35), radius: 12, x: 0, y: 6)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Calm full-screen gradient with a coral wash at the top fading toward a
/// faint violet at the bottom, so the glass mark has the brand's coral→violet
/// identity to refract. Adapts to light/dark mode.
private struct LaunchBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(hex: 0x1A1418), Color(hex: 0x121022), Color(hex: 0x0E0E12)]
                    : [Color(hex: 0xFFF1EC), Color(hex: 0xF3EEFB), Color(hex: 0xF4F1EA)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [Color(hex: 0xFF6B6B).opacity(scheme == .dark ? 0.18 : 0.22), .clear],
                center: .top,
                startRadius: 0,
                endRadius: 420
            )
            RadialGradient(
                colors: [Color(hex: 0x7C5CFC).opacity(scheme == .dark ? 0.16 : 0.14), .clear],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 360
            )
        }
        .ignoresSafeArea()
    }
}

#Preview {
    LaunchView()
}
