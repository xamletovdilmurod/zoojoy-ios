import SwiftUI

/// Telegram-style skeleton placeholders — the Swift port of the RN
/// `components/Skeleton.tsx`. Show these (not a spinner) while a screen
/// loads cold (no cache): the layout looks already-built and real data
/// swaps in without a shift. Pair with ResponseCache so a cached screen
/// skips the skeleton entirely.

/// Animated shimmer sweep, applied to a group of skeleton shapes.
private struct ShimmerModifier: ViewModifier {
    @State private var x: CGFloat = -1
    var active: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                if active {
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [.white.opacity(0), .white.opacity(0.5), .white.opacity(0)],
                            startPoint: .leading, endPoint: .trailing
                        )
                        .frame(width: geo.size.width * 0.5)
                        .offset(x: x * geo.size.width * 1.5)
                        .allowsHitTesting(false)
                    }
                }
            }
            .clipped()
            .onAppear {
                guard active else { return }
                withAnimation(.linear(duration: 1.15).repeatForever(autoreverses: false)) { x = 1 }
            }
    }
}

extension View {
    /// Sweep a bright band across skeleton placeholders.
    func shimmering(active: Bool = true) -> some View { modifier(ShimmerModifier(active: active)) }
}

private extension Color {
    /// Neutral skeleton fill that adapts to light/dark.
    static var skeletonBase: Color { Color(.systemGray5) }
}

/// A single filler bar. Pass `width: nil` to stretch to the container.
struct SkeletonBar: View {
    var width: CGFloat? = nil
    var height: CGFloat = 14
    var cornerRadius: CGFloat = 6
    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.skeletonBase)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : width, alignment: .leading)
    }
}

/// Chat / contact / list row: optional avatar + title + subtitle lines.
struct SkeletonRow: View {
    var avatar: Bool = true
    var lines: Int = 2
    var body: some View {
        HStack(spacing: 12) {
            if avatar {
                Circle().fill(Color.skeletonBase).frame(width: 52, height: 52)
            }
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBar(width: 170, height: 14)
                ForEach(0..<max(1, lines - 1), id: \.self) { _ in
                    SkeletonBar(height: 11)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
    }
}

/// Feed / listing card: thumbnail + title + meta lines.
struct SkeletonCard: View {
    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.skeletonBase)
                .frame(width: 72, height: 72)
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBar(width: 180, height: 16)
                SkeletonBar(width: 120, height: 12)
                SkeletonBar(width: 80, height: 12)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }
}

/// Repeats a skeleton shape N times with the shimmer running over all.
struct SkeletonList: View {
    enum Style { case row, card }
    var count: Int = 8
    var style: Style = .row

    var body: some View {
        VStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { _ in
                if style == .card { SkeletonCard() } else { SkeletonRow() }
            }
        }
        .padding(.horizontal)
        .shimmering()
        .accessibilityHidden(true)
    }
}
