import SwiftUI
import UIKit

/// A bottom sheet we present ourselves.
///
/// `.sheet` cannot be choreographed: UIKit owns the curve, the corner and the
/// dimming, and `presentationCornerRadius`/`presentationBackground` only
/// restyle what it has already decided to do. Everything about this one is
/// ours — the backdrop blurs and darkens on its own curve, the card springs up
/// with a little overshoot, and dragging it rubber-bands and throws.
///
/// Reduce Motion collapses the whole thing to a cross-fade; the sheet still
/// works, it just stops moving.
struct ZjSheet<SheetContent: View>: ViewModifier {
    @Binding var isPresented: Bool
    var cornerRadius: CGFloat = 32
    /// Fraction of the sheet's height it must be dragged past to dismiss.
    var dismissFraction: CGFloat = 0.28
    @ViewBuilder var sheet: () -> SheetContent

    @State private var drag: CGFloat = 0
    @State private var height: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var openSpring: Animation {
        reduceMotion ? .easeOut(duration: 0.22)
                     : .spring(response: 0.46, dampingFraction: 0.82)
    }
    private var closeSpring: Animation {
        reduceMotion ? .easeIn(duration: 0.18)
                     : .spring(response: 0.34, dampingFraction: 0.92)
    }

    func body(content: Content) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                content
                    .frame(width: geo.size.width, height: geo.size.height)
                    // The screen behind eases back a touch, the way a card
                    // dealt on top makes the table feel further away.
                    .scaleEffect(isPresented && !reduceMotion ? 0.965 : 1)
                    .animation(openSpring, value: isPresented)

                if isPresented {
                    backdrop
                    card
                        // Stops just short of the status bar so the screen
                        // underneath stays visible and the sheet reads as
                        // sitting on top of it.
                        .frame(maxHeight: geo.size.height * 0.93, alignment: .top)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
    }

    private var backdrop: some View {
        Color.black
            .opacity(0.42 * max(0, 1 - drag / max(height, 1)))
            .background(.ultraThinMaterial.opacity(0.9))
            .ignoresSafeArea()
            .transition(.opacity)
            .onTapGesture { close() }
            .accessibilityLabel(Text(t("common.close", "Закрыть")))
    }

    private var card: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.white.opacity(0.34))
                .frame(width: 38, height: 5)
                .padding(.top, 9)
                .padding(.bottom, 3)

            sheet()
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(Color.white.opacity(0.16), lineWidth: 1)
                )
                .ignoresSafeArea(edges: .bottom)
        )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.32), radius: 30, y: -6)
        .background(
            GeometryReader { geo in
                Color.clear.onAppear { height = geo.size.height }
            }
        )
        .offset(y: drag)
        .gesture(
            DragGesture()
                .onChanged { value in
                    // Downward drags follow the finger; upward ones barely
                    // move, so the sheet feels anchored rather than loose.
                    drag = value.translation.height > 0
                        ? value.translation.height
                        : value.translation.height / 9
                }
                .onEnded { value in
                    let thrown = value.predictedEndTranslation.height > height * dismissFraction
                    if thrown {
                        close()
                    } else {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.76)) { drag = 0 }
                    }
                }
        )
        .transition(
            reduceMotion
                ? .opacity
                : .move(edge: .bottom).combined(with: .opacity)
        )
        .animation(openSpring, value: isPresented)
    }

    private func close() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(closeSpring) {
            isPresented = false
            drag = 0
        }
    }
}

extension View {
    /// Present `sheet` as a bottom sheet this app animates itself. See `ZjSheet`.
    func zjSheet<SheetContent: View>(
        isPresented: Binding<Bool>,
        cornerRadius: CGFloat = 32,
        @ViewBuilder _ sheet: @escaping () -> SheetContent
    ) -> some View {
        modifier(ZjSheet(isPresented: isPresented, cornerRadius: cornerRadius, sheet: sheet))
    }
}
