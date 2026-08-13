import SwiftUI

/// A heart toggle that pops with a spring and emits a brief radial burst the
/// moment it becomes saved — the small tactile reward you expect when
/// favouriting something. Self-contained and reduce-motion friendly: when
/// motion is reduced the burst and overshoot are dropped and only the
/// filled/outline icon and colour change remain.
///
/// `isSaved` is the source of truth (owned by the caller's view model). The
/// button never mutates it directly; tapping calls `action`, and the burst is
/// driven purely by `isSaved` flipping false → true.
struct HeartBurstButton: View {
    let isSaved: Bool
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Brief scale overshoot applied on each toggle.
    @State private var pop = false
    /// Expanding ring + petals shown once per save.
    @State private var burst = false

    var body: some View {
        Button(action: action) {
            ZStack {
                burstLayer
                Image(systemName: isSaved ? "heart.fill" : "heart")
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(isSaved ? .pink : .secondary)
                    .scaleEffect(pop ? 1.28 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: isSaved)
        .onChange(of: isSaved) { _, nowSaved in
            guard !reduceMotion else { return }
            // Always give a little pop on toggle; only burst on save.
            withAnimation(.spring(response: 0.28, dampingFraction: 0.5)) { pop = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { pop = false }
            }
            guard nowSaved else { return }
            burst = false
            withAnimation(.easeOut(duration: 0.55)) { burst = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { burst = false }
        }
    }

    /// Expanding pink ring plus six small petals fanning outward. Rendered
    /// only mid-burst, so at rest the button is just the plain heart.
    @ViewBuilder
    private var burstLayer: some View {
        if burst && !reduceMotion {
            ZStack {
                Circle()
                    .stroke(Color.pink.opacity(0.55), lineWidth: 2)
                    .frame(width: 18, height: 18)
                    .scaleEffect(burst ? 2.6 : 0.3)
                    .opacity(burst ? 0 : 0.9)

                ForEach(0..<6, id: \.self) { i in
                    Circle()
                        .fill(Color.pink.opacity(0.85))
                        .frame(width: 3.5, height: 3.5)
                        .offset(y: burst ? -16 : -2)
                        .rotationEffect(.degrees(Double(i) / 6 * 360))
                        .opacity(burst ? 0 : 1)
                        .scaleEffect(burst ? 0.4 : 1)
                }
            }
            .allowsHitTesting(false)
        }
    }
}
