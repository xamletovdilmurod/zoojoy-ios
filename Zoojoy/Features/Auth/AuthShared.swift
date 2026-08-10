import SwiftUI
import UIKit

/// Coral identity palette shared across the ported auth screens — keeps
/// the RN look (coral primary, warm secondaries) without redefining any
/// of the Animals-domain helpers.
enum AuthPalette {
    static let coral = Color(red: 1.0, green: 0.42, blue: 0.42)        // #FF6B6B
    static let coralLight = Color(red: 1.0, green: 0.549, blue: 0.38)  // #FF8C61
    static let violet = Color(red: 0.486, green: 0.361, blue: 0.988)   // #7C5CFC

    /// Warm secondary text. Resolves to the brown #8B7E74 in light mode
    /// and the system secondary label in dark mode so captions stay
    /// legible on a dark canvas.
    static let warm = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.secondaryLabel
            : UIColor(red: 0.545, green: 0.494, blue: 0.455, alpha: 1) // #8B7E74
    })

    /// The full-screen auth backdrop. Stays the warm cream #FFF5F0 in
    /// light mode but follows the system background in dark mode, so the
    /// adaptive (.primary) titles drawn on top remain readable in both.
    static let cream = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor.systemBackground
            : UIColor(red: 1.0, green: 0.961, blue: 0.945, alpha: 1) // #FFF5F0
    })

    /// The coral→coral diagonal used on every primary CTA in RN.
    static let primaryGradient = LinearGradient(
        colors: [coralLight, coral],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// Decorative paw-print backdrop — the SwiftUI counterpart to RN's
/// `PawBackground`. A handful of faint, blurred coral paw glyphs scattered
/// behind the form, plus two soft radial glows, so the auth canvas reads
/// premium without competing with the foreground card. Purely cosmetic and
/// non-interactive.
struct AuthPawBackdrop: View {
    var body: some View {
        ZStack {
            AuthPalette.cream.ignoresSafeArea()

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                ZStack {
                    RadialGradient(
                        colors: [AuthPalette.coral.opacity(0.18), .clear],
                        center: .topTrailing, startRadius: 0, endRadius: w * 0.9
                    )
                    RadialGradient(
                        colors: [AuthPalette.violet.opacity(0.12), .clear],
                        center: .bottomLeading, startRadius: 0, endRadius: w * 0.9
                    )

                    paw(x: 0.12 * w, y: 0.14 * h, size: 58, angle: -18, opacity: 0.07)
                    paw(x: 0.86 * w, y: 0.26 * h, size: 44, angle: 22, opacity: 0.06)
                    paw(x: 0.22 * w, y: 0.58 * h, size: 36, angle: 10, opacity: 0.05)
                    paw(x: 0.78 * w, y: 0.72 * h, size: 70, angle: -12, opacity: 0.07)
                    paw(x: 0.5 * w, y: 0.9 * h, size: 40, angle: 30, opacity: 0.05)
                }
                .ignoresSafeArea()
            }
            .allowsHitTesting(false)
        }
    }

    private func paw(x: CGFloat, y: CGFloat, size: CGFloat, angle: Double, opacity: Double) -> some View {
        Image(systemName: "pawprint.fill")
            .font(.system(size: size))
            .foregroundStyle(AuthPalette.coral.opacity(opacity))
            .rotationEffect(.degrees(angle))
            .position(x: x, y: y)
    }
}

/// Staggered entrance for an element of the auth form: starts slightly
/// lower and transparent, then fades + springs up into place. Drive it
/// with a single `appeared` flag that the screen flips to `true` in a
/// short `onAppear` `withAnimation`; `index` offsets each element so the
/// logo/title/fields/button cascade in one after another.
struct AuthAppear: ViewModifier {
    let appeared: Bool
    var index: Int = 0
    var distance: CGFloat = 22

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : distance)
            // A touch of scale and blur turns a slide into something that
            // reads as arriving rather than scrolling: the row resolves into
            // focus as it settles. Both land before the spring finishes so
            // the text is never soft by the time it is still.
            .scaleEffect(appeared ? 1 : 0.965, anchor: .top)
            .blur(radius: appeared ? 0 : 3)
            .animation(
                reduceMotionOn
                    ? .easeOut(duration: 0.2)
                    : .spring(response: 0.52, dampingFraction: 0.78)
                        .delay(Double(index) * 0.055),
                value: appeared
            )
    }

    private var reduceMotionOn: Bool {
        UIAccessibility.isReduceMotionEnabled
    }
}

/// A short horizontal shake — the standard "that was wrong" gesture. Bump
/// `trigger` to play it; the field jolts and settles rather than sliding,
/// so it reads as a correction and not as a transition.
struct AuthShake: ViewModifier {
    var trigger: Int

    func body(content: Content) -> some View {
        content.modifier(_ShakeGeometry(animatableData: CGFloat(trigger)))
            .animation(.interpolatingSpring(stiffness: 340, damping: 9), value: trigger)
    }
}

private struct _ShakeGeometry: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard !UIAccessibility.isReduceMotionEnabled else { return ProjectionTransform(.identity) }
        let travel = sin(animatableData * .pi * 3) * 7
        return ProjectionTransform(CGAffineTransform(translationX: travel, y: 0))
    }
}

extension View {
    /// Staggered fade + slide-up entrance. See `AuthAppear`.
    func authAppear(_ appeared: Bool, index: Int = 0, distance: CGFloat = 22) -> some View {
        modifier(AuthAppear(appeared: appeared, index: index, distance: distance))
    }

    /// Shake once each time `trigger` changes. See `AuthShake`.
    func authShake(_ trigger: Int) -> some View {
        modifier(AuthShake(trigger: trigger))
    }
}

/// Haptics for the auth screens, in one place so the whole flow speaks with
/// the same hand: a tick when a field takes focus, a knock when something is
/// rejected, a lift when the account is made.
enum AuthHaptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func focus() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
    static func reject() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Gentle press-scale for the auth CTAs — the button dips to 0.96 while
/// held, mirroring the RN `activeOpacity` tactile feedback.
struct AuthPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Field label eyebrow — the tiny black uppercase caption above each
/// RN text input.
struct AuthFieldLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .black))
            .tracking(1.2)
            .foregroundStyle(AuthPalette.warm)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Icon-leading rounded input matching the RN `Field` component. Wraps a
/// TextField or SecureField passed as `content` so we can keep the same
/// chrome for both.
struct AuthInputRow<Content: View>: View {
    let icon: String
    var trailing: AnyView? = nil
    /// When `true` the row lifts its border to a coral glow — pass a
    /// `@FocusState`-derived bool so the active field is obvious.
    var isFocused: Bool = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(isFocused ? AuthPalette.coral : AuthPalette.warm)
                .frame(width: 20)
                .scaleEffect(isFocused ? 1.12 : 1)
                .symbolEffect(.bounce, value: isFocused)
            content()
                .textFieldStyle(.plain)
            if let trailing { trailing }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color.zjElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    // The focused edge is a gradient rather than a flat tint,
                    // so the row looks lit from the top-left instead of
                    // outlined — the same light the glass cards use.
                    LinearGradient(
                        colors: isFocused
                            ? [AuthPalette.coral.opacity(0.85), AuthPalette.coral.opacity(0.35)]
                            : [AuthPalette.coral.opacity(0.18), AuthPalette.coral.opacity(0.18)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    lineWidth: isFocused ? 1.7 : 1
                )
        )
        // Grows a hair when it takes focus, which reads as the row coming
        // forward to meet the keyboard rather than merely changing colour.
        .scaleEffect(isFocused ? 1.014 : 1, anchor: .center)
        .shadow(color: AuthPalette.coral.opacity(isFocused ? 0.22 : 0),
                radius: isFocused ? 14 : 10, y: isFocused ? 6 : 4)
        .animation(.spring(response: 0.34, dampingFraction: 0.7), value: isFocused)
    }
}

/// The coral gradient primary button used on every auth CTA.
struct AuthPrimaryButton: View {
    let title: String
    var icon: String? = "arrow.right"
    var busy: Bool = false
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Text(title).font(.system(size: 16, weight: .black))
                    if let icon { Image(systemName: icon).font(.system(size: 16, weight: .bold)) }
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(AuthPalette.primaryGradient)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: AuthPalette.coral.opacity(disabled || busy ? 0 : 0.4),
                    radius: 18, y: 10)
            .opacity(disabled || busy ? 0.6 : 1)
        }
        .buttonStyle(AuthPressStyle())
        .disabled(disabled || busy)
    }
}

/// Circular icon hero (gradient-filled rounded square) used in the
/// register / forgot / add-account headers.
struct AuthIconHero: View {
    let icon: String
    var gradient: LinearGradient = AuthPalette.primaryGradient
    var size: CGFloat = 96
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
            .fill(gradient)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: icon)
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(.white)
            )
    }
}

/// "Continue with Google" button — white card with the 4-colour G mark,
/// mirroring the RN `GoogleSignInButton` chrome.
struct AuthGoogleButton: View {
    var label: String? = nil
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                GoogleGMark(size: 18)
                Text(label ?? t("auth.google.signIn", "Войти через Google"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(red: 0.12, green: 0.12, blue: 0.12))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(red: 0.898, green: 0.878, blue: 0.855), lineWidth: 1)
            )
            .opacity(disabled ? 0.45 : 1)
        }
        .disabled(disabled)
    }
}

/// "Continue with Telegram" button — Telegram-blue card with a paper-plane
/// mark. Opens the bot-driven signup / login flow (phone-share verified).
struct AuthTelegramButton: View {
    var label: String? = nil
    var disabled: Bool = false
    let action: () -> Void

    private static let tgBlue = Color(red: 0.157, green: 0.635, blue: 0.859)   // #28A2DB

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                Text(label ?? t("auth.telegram.signIn", "Войти через Telegram"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Self.tgBlue)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(disabled ? 0.45 : 1)
        }
        .disabled(disabled)
    }
}

/// Google "G" four-colour mark — four arcs of the brand ring plus the
/// blue crossbar, drawn with SwiftUI shapes so it stays crisp at any
/// size and ships no asset.
struct GoogleGMark: View {
    var size: CGFloat = 18

    private static let red = Color(red: 0.918, green: 0.263, blue: 0.208)    // #EA4335
    private static let yellow = Color(red: 0.984, green: 0.737, blue: 0.020) // #FBBC05
    private static let green = Color(red: 0.204, green: 0.659, blue: 0.325)  // #34A853
    private static let blue = Color(red: 0.259, green: 0.522, blue: 0.957)   // #4285F4

    var body: some View {
        let lw = size * 0.22
        ZStack {
            arc(from: -45, to: 50).stroke(Self.blue, style: .init(lineWidth: lw))
            arc(from: 50, to: 140).stroke(Self.green, style: .init(lineWidth: lw))
            arc(from: 140, to: 230).stroke(Self.yellow, style: .init(lineWidth: lw))
            arc(from: 230, to: 315).stroke(Self.red, style: .init(lineWidth: lw))
            // Blue crossbar from centre to the right edge.
            Rectangle()
                .fill(Self.blue)
                .frame(width: size * 0.30, height: lw)
                .offset(x: size * 0.20, y: 0)
        }
        .frame(width: size, height: size)
    }

    private func arc(from start: Double, to end: Double) -> Path {
        Path { p in
            let r = (size - size * 0.22) / 2
            p.addArc(center: CGPoint(x: size / 2, y: size / 2),
                     radius: r,
                     startAngle: .degrees(start),
                     endAngle: .degrees(end),
                     clockwise: false)
        }
    }
}

/// Success / failure result card shared by the deep-link landing screens
/// (verify-email, Google callback errors).
struct AuthResultCard: View {
    let success: Bool
    let title: String
    let message: String
    let ctaTitle: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            AuthIconHero(
                icon: success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                gradient: success
                    ? LinearGradient(colors: [Color.green.opacity(0.85), Color.green], startPoint: .top, endPoint: .bottom)
                    : AuthPalette.primaryGradient,
                size: 96
            )
            Text(title)
                .font(.system(size: 26, weight: .black))
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 15))
                .foregroundStyle(AuthPalette.warm)
                .multilineTextAlignment(.center)
            AuthPrimaryButton(title: ctaTitle, icon: nil, action: action)
                .padding(.top, 8)
        }
        .padding(24)
    }
}

/// Bouncing-cat stand-in for the RN `BouncingCat` loader — a pulsing
/// paw used on the verify / Google idle states.
struct AuthBouncingCat: View {
    var size: CGFloat = 96
    @State private var up = false
    var body: some View {
        Image(systemName: "cat.fill")
            .font(.system(size: size * 0.6))
            .foregroundStyle(AuthPalette.coral)
            .offset(y: up ? -10 : 10)
            .animation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true), value: up)
            .onAppear { up = true }
    }
}
