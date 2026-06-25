import SwiftUI

/// A one-shot celebration overlay: when `trigger` increments, a fan of coral/
/// violet/gold shards bursts upward with a success haptic, an expanding ring,
/// and a brief "Готово!" label that scales in then fades. Drop it as an
/// `.overlay` (it ignores hits). Reduce-Motion collapses to a checkmark pop.
struct CelebrationBurst: View {
    var trigger: Int
    /// Caption shown on fire (e.g. "Готово!"). Empty hides the label.
    var caption: String = ""

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var shards: [Shard] = []
    @State private var exploded = false
    @State private var ringScale: CGFloat = 0.2
    @State private var ringOpacity: Double = 0
    @State private var labelIn = false
    @State private var checkIn = false

    private static let palette: [Color] =
        [WorkPalette.coral, WorkPalette.violet, WorkPalette.gold, WorkPalette.status(.done)]

    struct Shard: Identifiable {
        let id = UUID()
        var color: Color
        var dx: CGFloat
        var dy: CGFloat
        var rot: Double
        var len: CGFloat
    }

    var body: some View {
        ZStack {
            if !reduceMotion {
                Circle()
                    .stroke(WorkPalette.status(.done).opacity(ringOpacity), lineWidth: 3)
                    .frame(width: 80, height: 80)
                    .scaleEffect(ringScale)

                ForEach(shards) { s in
                    Capsule()
                        .fill(s.color)
                        .frame(width: s.len * 0.45, height: s.len)
                        .rotationEffect(.degrees(s.rot))
                        .offset(x: exploded ? s.dx : 0, y: exploded ? s.dy + 36 : 0)
                        .scaleEffect(exploded ? 0.5 : 1)
                        .opacity(exploded ? 0 : 1)
                }
            } else if checkIn {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 44)).foregroundStyle(WorkPalette.status(.done))
                    .transition(.scale.combined(with: .opacity))
            }

            if labelIn, !caption.isEmpty {
                Text(caption)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(WorkPalette.status(.done))
                    .scaleEffect(labelIn ? 1 : 0.4)
                    .opacity(labelIn ? 1 : 0)
                    .offset(y: -54)
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, new in if new > 0 { fire() } }
    }

    private func fire() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { labelIn = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) {
            withAnimation(.easeOut(duration: 0.3)) { labelIn = false }
        }

        guard !reduceMotion else {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.55)) { checkIn = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                withAnimation(.easeOut(duration: 0.25)) { checkIn = false }
            }
            return
        }

        exploded = false
        ringScale = 0.2
        ringOpacity = 0.85
        shards = (0..<14).map { _ in
            let angle = Double.random(in: (-Double.pi * 0.92)...(-Double.pi * 0.08)) // upward fan
            let dist = CGFloat.random(in: 60...132)
            return Shard(color: Self.palette.randomElement() ?? WorkPalette.coral,
                         dx: CGFloat(cos(angle)) * dist,
                         dy: CGFloat(sin(angle)) * dist,
                         rot: Double.random(in: 0...360),
                         len: CGFloat.random(in: 9...15))
        }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.62)) {
                exploded = true
                ringScale = 2.7
                ringOpacity = 0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { shards = [] }
    }
}
