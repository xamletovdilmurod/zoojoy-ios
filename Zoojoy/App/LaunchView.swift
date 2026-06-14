import SwiftUI

/// Polished app-entrance animation shown while `AuthStore` validates the
/// stored session. A coral glass backdrop, the paw/Z mark springing in with
/// a soft halo, then the wordmark and a slim progress hint fading up. Kept
/// lightweight so it paints on the first frame, before the session check
/// finishes. The crossfade/scale handoff into the real app lives in
/// `RootView`, so this view only owns the entrance — never the timing of the
/// switch itself.
struct LaunchView: View {
    /// Brand coral, matching the asset-catalog AccentColor (1.0, 0.42, 0.42).
    private static let coral = Color(hex: 0xFF6B6B)
    private static let coralDeep = Color(hex: 0xE8553F)

    /// Drives the staged entrance. Toggled once on appear so the spring runs
    /// exactly one time per launch.
    @State private var entered = false
    /// Gentle, continuous halo breathing behind the mark.
    @State private var pulse = false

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
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.62)) {
                entered = true
            }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }

    // MARK: - Mark

    private var logo: some View {
        ZStack {
            // Soft breathing halo so the mark reads as alive, not static.
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Self.coral.opacity(0.35), .clear],
                        center: .center,
                        startRadius: 8,
                        endRadius: 96
                    )
                )
                .frame(width: 188, height: 188)
                .scaleEffect(pulse ? 1.06 : 0.92)
                .opacity(entered ? 1 : 0)

            // Thin glass ring that gives the coin a rim of light.
            Circle()
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                .background(Circle().fill(.ultraThinMaterial))
                .frame(width: 124, height: 124)
                .shadow(color: Self.coral.opacity(0.30), radius: 18, x: 0, y: 10)
                .scaleEffect(entered ? 1 : 0.6)
                .opacity(entered ? 1 : 0)

            // The paw/Z mark itself, in the brand coral gradient.
            Image(systemName: "pawprint.fill")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Self.coral, Self.coralDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .scaleEffect(entered ? 1 : 0.4)
                .opacity(entered ? 1 : 0)
                .rotationEffect(.degrees(entered ? 0 : -12))
        }
    }

    private var wordmark: some View {
        Text("Zoojoy")
            .font(.system(size: 30, weight: .bold, design: .rounded))
            .foregroundStyle(.primary)
            .opacity(entered ? 1 : 0)
            .offset(y: entered ? 0 : 12)
    }

    // MARK: - Progress hint

    private var progress: some View {
        VStack {
            Spacer()
            ProgressView()
                .controlSize(.regular)
                .tint(Self.coral)
                .opacity(entered ? 0.85 : 0)
                .padding(.bottom, 56)
        }
        .ignoresSafeArea()
    }
}

/// Calm full-screen gradient with a faint coral wash at the top, so the glass
/// mark has something warm to refract. Adapts to light/dark mode.
private struct LaunchBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(hex: 0x1A1418), Color(hex: 0x0E0E12)]
                    : [Color(hex: 0xFFF1EC), Color(hex: 0xF4F1EA)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [Color(hex: 0xFF6B6B).opacity(scheme == .dark ? 0.18 : 0.22), .clear],
                center: .top,
                startRadius: 0,
                endRadius: 420
            )
        }
        .ignoresSafeArea()
    }
}

#Preview {
    LaunchView()
}
